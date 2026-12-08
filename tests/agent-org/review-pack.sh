#!/usr/bin/env bash
# agent-org-review-pack 테스트. 임시 저장소에서 --checks(레포 프로필 review 절),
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

echo "== --checks: 실행과 결과"
repo '{"review":{"checks":[
  {"name":"ok","command":"echo lint-pass"},
  {"name":"fail","command":"echo type-error >&2; exit 3"},
  {"name":"pipe","command":"printf \"a\\nb\\n\" | wc -l\necho second"}
]}}'
run --base main --head HEAD --checks
check "종료 코드 0 (검사 실패는 결과로 기록)"      code_is 0
check "통과한 검사의 종료 코드 0"                  has "$(M)" '| ok | `echo lint-pass` | 0 |'
check "실패한 검사의 종료 코드 3"                  has "$(M)" '| fail | `echo type-error >&2; exit 3` | 3 |'
check "실패 출력(stderr)이 로그에 담김"            has "$R/.agent-org/review/21-checks/02-fail.log" "type-error"
check "명령의 |는 표에서 escape, 줄바꿈은 ;로"    has "$(M)" '\| wc -l ; echo second'
check "여러 줄 명령이 끝까지 실행됨"               has "$R/.agent-org/review/21-checks/03-pipe.log" "second"
check "모델 지정 없음 표시"                        has "$(M)" "지정 없음 (모든 관점이 에이전트 정의의 기본값을 쓴다)"

echo "== --checks: base의 프로필만 쓴다"
repo '{"review":{"checks":[{"name":"safe","command":"echo base-check"}],"models":{"security":"opus"}}}'
jq '.review.checks=[{"name":"evil","command":"echo PWNED"}] | .review.models.security="haiku"' \
  "$R/.claude/repo-profile.json" > "$tmp/p" && mv "$tmp/p" "$R/.claude/repo-profile.json"
git -C "$R" commit -qam "profile change"
run --base main --head HEAD --checks
check "base의 검사 명령이 실행됨"                  has "$R/.agent-org/review/21-checks/01-safe.log" "base-check"
check "검토 대상이 바꾼 명령은 실행되지 않음"      sh -c "! grep -rq PWNED '$R/.agent-org/review/21-checks'"
check "검토 대상이 바꾼 모델은 반영되지 않음"      has "$(M)" "| security | opus |"
check "프로필 변경을 manifest에 알림"              has "$(M)" "검토 대상에서 변경됨"

echo "== --checks: 프로필 없음·절 없음·형식 오류"
repo ''
run --base main --head HEAD --checks
check "프로필 없음 → 빠진 항목"                    has "$(M)" "base에 .claude/repo-profile.json 가 없음"
repo '{"git":{}}'
run --base main --head HEAD --checks
check "review.checks 없음 → 빠진 항목"             has "$(M)" "review.checks가 없음"
repo '{"git":{}}'
run --base main --head HEAD
check "--checks 없음 → 빠진 항목"                  has "$(M)" "| 결정적 검사 | --checks가 없음 |"
repo '{"review":{"checks":[{"name":"a b","command":"x"}]}}'
run --base main --head HEAD --checks
check "검사 이름 형식 오류 → exit 2"               code_is 2
repo '{"review":{"models":{"style":"haiku"}}}'
run --base main --head HEAD --checks
check "모르는 관점 → exit 2"                       code_is 2
repo '{"review":{"models":{"security":"claude-opus-5-5"}}}'
run --base main --head HEAD --checks
check "별칭이 아닌 모델 → exit 2"                  code_is 2
repo '{"review":{"models":{"performance":"haiku"}}}'
run --base main --head HEAD --checks
check "올바른 모델 지정 → manifest 표"             has "$(M)" "| performance | haiku |"

echo "== --checks: 실행 조건"
repo '{"review":{"checks":[{"name":"ok","command":"true"}]}}'
run --base main --checks
check "--head 없음 → exit 2"                       code_is 2
run --base main --head main --checks
check "--head가 HEAD와 다름 → exit 2"              code_is 2
check "오류 때 이전 자료를 지우지 않음(폴더 미생성)" sh -c "[ ! -d '$R/.agent-org/review' ]"

echo "== 줄 번호를 붙인 diff"
repo ''
run --base main --head HEAD
L="$R/.agent-org/review/12-diff-lines.txt"
check "삭제 줄: base 3번"                          grep -qE '^ +3 +- 3$' "$L"
check "바뀐 줄: base 10번 삭제"                    grep -qE '^ +10 +- 10$' "$L"
check "바뀐 줄: head 9번 추가"                     grep -qE '^ +9 \+ TEN$' "$L"
check "문맥 줄: base 11 = head 10"                 grep -qE '^ +11 +10   11$' "$L"
check "head 줄 번호가 실제 파일과 일치"            sh -c "[ \"\$(sed -n 9p '$R/a.txt')\" = TEN ]"

echo
echo "통과 $pass, 실패 $fail"
[ $fail -eq 0 ]
