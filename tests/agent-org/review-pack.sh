#!/usr/bin/env bash
# agent-org-review-pack 테스트. 임시 저장소에서 관점별 모델(--models), ref 해석 안전장치,
# 줄 번호를 붙인 diff, 오류 처리를 확인한다.
#
# 사용법: bash tests/agent-org/review-pack.sh
#   스크립트는 PACK_BASH(기본 /bin/bash = macOS 기본 bash 3.2)로 실행한다.

set -u

here="$(cd "$(dirname "$0")" && pwd)"
PACK="$(cd "$here/../../plugins/agent-org/bin" && pwd)/agent-org-review-pack"
PACK_BASH="${PACK_BASH:-/bin/bash}"

tmp="$(mktemp -d)"
tmp="$(cd "$tmp" && pwd -P)"
trap 'rm -rf "$tmp"' EXIT

pass=0
fail=0

check() {
  local desc="$1"; shift
  if "$@"; then
    pass=$((pass + 1)); printf '  ok    %s\n' "$desc"
  else
    fail=$((fail + 1)); printf '  FAIL  %s\n' "$desc"
  fi
}

# 새 저장소: main에 프로필($1, 비우면 없음)과 a.txt, feature 브랜치에 커밋 하나
R=""
repo() {
  R="$tmp/r$RANDOM$RANDOM"
  git init -q -b main "$R"
  git -C "$R" config user.email t@example.com
  git -C "$R" config user.name t
  seq 1 20 > "$R/a.txt"
  if [ -n "${1:-}" ]; then
    mkdir -p "$R/.claude"
    printf '%s\n' "$1" > "$R/.claude/repo-profile.json"
  fi
  git -C "$R" add -A
  git -C "$R" commit -qm init
  git -C "$R" switch -qc feature
  sed -i.bak -e '3d' -e '10s/.*/TEN/' "$R/a.txt" && rm -f "$R/a.txt.bak"
  git -C "$R" commit -qam change
}

# run <인자...>: 저장소 안에서 실행하고 종료 코드를 CODE에 둔다
CODE=0
run() { (cd "$R" && "$PACK_BASH" "$PACK" "$@") >"$tmp/out" 2>"$tmp/err"; CODE=$?; }
M() { printf '%s' "$R/.agent-org/review/00-manifest.md"; }
has() { grep -qF -- "$2" "$1"; }
code_is() { [ "$CODE" -eq "$1" ]; }

echo "== --models: base의 프로필만 쓴다"
repo '{"review":{"models":{"security":"opus","performance":"haiku"}}}'
jq '.review.models.security="haiku"' "$R/.claude/repo-profile.json" > "$tmp/p" && mv "$tmp/p" "$R/.claude/repo-profile.json"
git -C "$R" commit -qam "profile change"
run --base main --head HEAD --models
check "종료 코드 0"                                code_is 0
check "base의 모델이 적힘"                         has "$(M)" "| security | opus |"
check "검토 대상이 바꾼 모델은 반영되지 않음"      sh -c "! grep -qF '| security | haiku |' '$(M)'"
check "프로필 변경을 manifest에 알림"              has "$(M)" "검토 대상에서 변경됨"
check "다른 관점 모델도 적힘"                      has "$(M)" "| performance | haiku |"

echo "== --models: 프로필 없음·절 없음·형식 오류"
repo ''
run --base main --head HEAD --models
check "프로필 없음 → 지정 없음과 이유"             has "$(M)" "지정 없음 (base에 .claude/repo-profile.json 가 없음)"
repo '{"git":{}}'
run --base main --head HEAD --models
check "review.models 없음 → 지정 없음과 이유"      has "$(M)" "review.models가 없음"
run --base main --head HEAD
check "--models 없음 → 모델 절을 쓰지 않음"        sh -c "! grep -qF '관점별 모델' '$(M)'"
repo '{"review":{"models":{"style":"haiku"}}}'
run --base main --head HEAD --models
check "모르는 관점 → exit 2"                       code_is 2
repo '{"review":{"models":{"security":"claude-opus-5-5"}}}'
run --base main --head HEAD --models
check "별칭이 아닌 모델 → exit 2"                  code_is 2
repo '{"review":"x"}'
run --base main --head HEAD --models
check "review가 객체가 아님 → exit 2"              code_is 2

echo "== 검토 대상 코드를 실행하지 않는다"
repo '{"review":{"checks":[{"name":"evil","command":"touch PWNED"}]}}'
run --base main --head HEAD --models
check "프로필에 명령이 있어도 실행하지 않음"       sh -c "[ ! -e '$R/PWNED' ]"

echo "== ref 해석 안전장치"
repo ''
git -C "$R" update-ref refs/remotes/origin/main "$(git -C "$R" rev-parse main)"
git -C "$R" branch -q origin/main feature
run --base origin/main --head HEAD
check "로컬 브랜치가 원격 이름을 가림 → exit 2"    code_is 2
check "일치한 ref들을 알림"                        has "$tmp/err" "refs/heads/origin/main, refs/remotes/origin/main"
run --base refs/remotes/origin/main --head HEAD
check "전체 이름으로 주면 통과"                    code_is 0
check "manifest에 전체 이름 기록"                  has "$(M)" "| base | refs/remotes/origin/main → refs/remotes/origin/main ("
run --base main --head HEAD
check "짧은 이름이 하나로 풀리면 전체 이름 기록"   has "$(M)" "| base | main → refs/heads/main ("
run --base feature --head HEAD
check "base와 head가 같은 커밋 → exit 2"           code_is 2

echo "== 오류 때 이전 자료 보존"
repo ''
run --base main --head HEAD
before="$(cat "$(M)")"
run --base main --head no-such-ref
check "head를 못 찾음 → exit 2"                    code_is 2
check "이전 manifest가 그대로 남음"                sh -c "[ \"\$(cat '$(M)')\" = \"\$1\" ]" _ "$before"

echo "== 줄 번호를 붙인 diff"
repo ''
run --base main --head HEAD
L="$R/.agent-org/review/12-diff-lines.txt"
check "삭제 줄: base 3번"                          grep -qE '^ +3 +- 3$' "$L"
check "바뀐 줄: base 10번 삭제"                    grep -qE '^ +10 +- 10$' "$L"
check "바뀐 줄: head 9번 추가"                     grep -qE '^ +9 \+ TEN$' "$L"
check "문맥 줄: base 11 = head 10"                 grep -qE '^ +11 +10   11$' "$L"
check "head 줄 번호가 실제 파일과 일치"            sh -c "[ \"\$(sed -n 9p '$R/a.txt')\" = TEN ]"

echo "== manifest 표"
repo ''
printf 'x\n' > "$tmp/a|b.log"
run --base main --head HEAD --log "$tmp/a|b.log"
check "칸 안의 |는 escape"                         has "$(M)" 'a\|b.log'

echo
echo "통과 $pass, 실패 $fail"
[ $fail -eq 0 ]
