#!/usr/bin/env bash
# PreToolUse(Write|Edit|MultiEdit|NotebookEdit) 가드
#   1. 보호 브랜치(기본 main·master)에서 파일 편집을 차단한다.
#   2. 통합 브랜치(프로필의 integrationBranchPattern)에서 파일 편집을 차단한다.
#      단, integrationEditAllowPaths에 적은 경로는 통과시킨다.
#
# Why: "main에서 작업하지 않는다"는 규칙은 지시문만으로는 뚫린다. 브랜치를 만들었다고
# 보고한 뒤 checkout이 끼어 main으로 돌아온 채 파일을 쓴 사례가 있다. 통합 브랜치에
# 직접 커밋하면 주제별 PR 단위가 사라져 리뷰·되돌리기가 어려워진다. 편집 시점마다
# 물리적으로 검사한다. (원본: poke-korea의 block-main-branch-edit.sh,
# block-version-root-edit.sh)
#
# 판별 기준은 편집 대상 파일이 속한 저장소다. 훅의 실행 위치나 CLAUDE_PROJECT_DIR은
# worktree 안에서도 세션을 시작한 위치를 가리킬 수 있어 쓰지 않는다.
# https://code.claude.com/docs/en/hooks#reference-scripts-by-path
#
# 입력: stdin JSON { tool_name, tool_input: { file_path | notebook_path, ... }, cwd, ... }
# 출력: 차단 시 permissionDecision "deny" JSON, 통과 시 빈 출력.

. "$(dirname "$0")/lib.sh"
require_jq

input="$(cat)"
file_path="$(printf '%s' "$input" | jq -r '.tool_input.file_path // .tool_input.notebook_path // empty')"
[ -z "$file_path" ] && exit 0

# 상대 경로면 cwd 기준으로 바꾼다 (Write·Edit은 항상 절대 경로를 준다)
case "$file_path" in
  /*) ;;
  *)
    cwd="$(printf '%s' "$input" | jq -r '.cwd // empty')"
    [ -n "$cwd" ] && file_path="$cwd/$file_path"
    ;;
esac

# 새 디렉터리에 쓰는 경우도 판별하도록, 존재하는 가장 가까운 상위 디렉터리를 찾는다.
dir="$(dirname "$file_path")"
while [ ! -d "$dir" ]; do
  parent="$(dirname "$dir")"
  [ "$parent" = "$dir" ] && exit 0
  dir="$parent"
done

# 저장소 밖이면 대상이 아니다.
root="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || exit 0
branch="$(git -C "$root" branch --show-current 2>/dev/null)"
# detached HEAD 등 브랜치가 없으면 대상이 아니다.
[ -z "$branch" ] && exit 0

load_profile "$root"
base="$(default_base "$root")"

if is_protected "$branch"; then
  deny "'${branch}'는 보호 브랜치라 파일을 편집할 수 없습니다. 작업 브랜치를 만든 뒤 진행하세요.

  git fetch origin
  git switch -c <작업-브랜치> --no-track ${base}

--no-track: 원격 브랜치에서 분기해도 upstream을 걸지 않아, 이후 push가 ${base}로 가는 사고를 막습니다.
이미 편집한 내용이 있으면 git stash push -u → 브랜치 생성 → git stash pop 순서로 옮깁니다."
fi

if [ -n "$INTEGRATION_PATTERN" ] && printf '%s' "$branch" | grep -qE "$INTEGRATION_PATTERN"; then
  # 레포 루트 기준 상대 경로. 심볼릭 링크 경로 차이를 피하려고 git이 계산한 접두어를 쓴다.
  prefix="$(git -C "$dir" rev-parse --show-prefix 2>/dev/null)"
  if [ "$dir" = "$file_path" ]; then
    rel="${prefix%/}"
  else
    rel="${prefix}${file_path#"$dir"/}"
  fi
  for p in ${ALLOW_PATHS[@]+"${ALLOW_PATHS[@]}"}; do
    p="${p%/}"
    if [ "$rel" = "$p" ]; then exit 0; fi
    case "$rel" in "$p"/*) exit 0 ;; esac
  done

  deny "'${branch}'는 통합 브랜치라 파일을 직접 편집할 수 없습니다. 통합 브랜치에는 작업 브랜치의 PR만 머지합니다.

  git switch -c <작업-브랜치> ${branch}

규칙: ${PROFILE_FILE} 의 git.integrationBranchPattern"
fi

exit 0
