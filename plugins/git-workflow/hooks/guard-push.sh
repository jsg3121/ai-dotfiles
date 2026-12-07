#!/usr/bin/env bash
# PreToolUse(Bash) 가드: 보호 브랜치(기본 main·master)로 향하는 git push를 차단한다.
#
# Why: 브랜치 이름만 봐서는 push 목적지를 알 수 없다. 로컬 브랜치가 feature/A인데
# upstream이 origin/main이면 인자 없는 `git push`가 A의 커밋을 main에 올린다.
# 원격 브랜치에서 분기하면 branch.autoSetupMerge 기본값(true) 때문에 upstream이
# 자동으로 걸린다 — https://git-scm.com/docs/git-branch#Documentation/git-branch.txt-branchautoSetupMerge
# GitHub 브랜치 보호가 있어도 push가 거부된 뒤에야 알게 되므로, 실행 시점에 막는다.
# (원본: poke-korea의 guard-git-push.sh)
#
# 한계: 명령 문자열의 패턴으로 판별한다. git alias, 스크립트 파일 안의 push, 변수로 조립한 명령,
# `cd 다른곳 && git push`의 위치는 정확히 판별하지 못한다. 최종 방어선은 원격의 브랜치 보호다.
#
# 입력: stdin JSON { tool_name, tool_input: { command }, cwd, ... }
# 출력: 차단 시 permissionDecision "deny" JSON, 통과 시 빈 출력.

. "$(dirname "$0")/lib.sh"

input="$(cat)"

# jq가 없으면: push로 보이는 명령만 막고 나머지 Bash는 통과시킨다.
if ! command -v jq >/dev/null 2>&1; then
  printf '%s' "$input" | grep -q 'push' || exit 0
  require_jq
fi

command="$(printf '%s' "$input" | jq -r '.tool_input.command // empty')"

# grep은 줄 단위로 맞추므로 한 줄로 편다. 줄 이음(\+줄바꿈)은 공백, 줄바꿈은 명령 구분(;)으로.
command="${command//\\$'\n'/ }"
command="${command//$'\n'/;}"

# 토큰 경계. 앞: 줄 시작·명령 구분·괄호·따옴표·백틱·공백. 뒤: 공백·명령 구분·닫는 괄호·따옴표·백틱·줄 끝.
# (git push ...), bash -c "git push ...", git push origin main&& ... 같은 형태도 잡기 위해서다.
B="(^|[;&|()[:space:]\"'\`])"
E="([[:space:];&|)\"'\`]|\$)"
# git 전역 옵션(-C <경로>, -c <키=값>, --no-pager 등)과 그 값
OPTS='(-[^[:space:]]+([[:space:]]+[^-[:space:]][^[:space:]]*)?[[:space:]]+)*'

# git push가 없으면 검사 대상이 아니다.
printf '%s' "$command" | grep -qE "${B}git[[:space:]]+([^;&|]*[[:space:]])?push${E}" || exit 0

# 원격과 무관하게 "push"를 쓰는 서브커맨드(git stash push 등)만 있으면 통과시킨다.
if printf '%s' "$command" | grep -qE "${B}git[[:space:]]+${OPTS}(stash|worktree|notes)[[:space:]]"; then
  printf '%s' "$command" | grep -qE "${B}git[[:space:]]+${OPTS}push${E}" || exit 0
fi

# 명령이 실행될 위치 기준으로 저장소를 판별한다.
cwd="$(printf '%s' "$input" | jq -r '.cwd // empty')"
[ -n "$cwd" ] && [ -d "$cwd" ] || cwd="$(pwd)"
root="$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null)"

if [ -n "$root" ]; then
  load_profile "$root"
  branch="$(git -C "$cwd" branch --show-current 2>/dev/null)"
  upstream="$(git -C "$cwd" rev-parse --abbrev-ref '@{upstream}' 2>/dev/null)"
else
  PROTECTED=(main master)
  branch=""
  upstream=""
fi

[ ${#PROTECTED[@]} -eq 0 ] && exit 0
names="$(printf '%s ' "${PROTECTED[@]}")"
names="${names% }"
re="$(protected_regex)"

GUIDE="

작업 브랜치로 push하세요:
  git push -u origin <작업-브랜치>

보호 브랜치(${names})는 PR로만 변경합니다."

# 1) 보호 브랜치를 직접 지정 (git push origin main, +main, refs/heads/main, --delete main)
if printf '%s' "$command" | grep -qE "push[^;&|]*[[:space:]\"']\+?(refs/heads/)?${re}${E}"; then
  deny "보호 브랜치로 직접 push할 수 없습니다.${GUIDE}"
fi

# 2) refspec의 목적지가 보호 브랜치 (HEAD:main, feature/x:refs/heads/main, :main)
if printf '%s' "$command" | grep -qE "push[^;&|]*[[:space:]\"'][^[:space:]]*:(refs/heads/)?${re}${E}"; then
  deny "refspec의 목적지가 보호 브랜치입니다.${GUIDE}"
fi

# 3) --all / --mirror: 로컬 보호 브랜치까지 함께 올라간다
if printf '%s' "$command" | grep -qE "push[^;&|]*[[:space:]]--(all|mirror)${E}"; then
  deny "--all/--mirror는 로컬 보호 브랜치까지 함께 push합니다. 브랜치를 지정해 push하세요.${GUIDE}"
fi

# 4) upstream이 보호 브랜치인 작업 브랜치: 인자 없는 git push가 보호 브랜치로 간다
if [ -n "$upstream" ] && [ -n "$branch" ] && ! is_protected "$branch" && is_protected "${upstream#*/}"; then
  deny "현재 브랜치 '${branch}'의 upstream이 '${upstream}'입니다. 이대로 push하면 작업 커밋이 보호 브랜치로 올라갑니다.

upstream을 다시 설정하세요:
  git branch --unset-upstream
  git push -u origin ${branch}"
fi

# 5) 현재 브랜치가 보호 브랜치
if [ -n "$branch" ] && is_protected "$branch"; then
  deny "현재 브랜치가 보호 브랜치 '${branch}'입니다.${GUIDE}"
fi

exit 0
