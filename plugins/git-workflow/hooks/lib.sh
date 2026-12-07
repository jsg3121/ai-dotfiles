# git-workflow 훅 공통 함수. guard-edit.sh, guard-push.sh가 source한다.
#
# 레포 프로필: <레포 루트>/.claude/repo-profile.json 의 "git" 절
#   protectedBranches          편집·push 모두 차단할 브랜치 이름 목록. 기본 ["main", "master"]
#   integrationBranchPattern   편집만 차단할 통합 브랜치의 정규식(grep -E). 기본 없음
#   integrationEditAllowPaths  통합 브랜치에서도 편집을 허용할 경로(레포 루트 기준). 기본 없음
#
# 판단할 수 없으면 막는다(fail closed). 보호 장치가 소리 없이 꺼지는 것보다 낫다.

# PreToolUse 차단: permissionDecision "deny" JSON을 출력하고 끝낸다.
# https://code.claude.com/docs/en/hooks#decision-control
# jq가 실패해 JSON을 못 만들면 빈 출력(=허용)이 되므로, 그때는 exit 2로 막는다.
deny() {
  jq -n --arg r "$1" '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "deny",
      permissionDecisionReason: $r
    }
  }' || { printf '%s\n' "$1" >&2; exit 2; }
  exit 0
}

# jq가 없으면 JSON을 만들 수 없으므로 exit 2로 막는다. stderr가 사유로 전달된다.
# https://code.claude.com/docs/en/hooks#exit-code-2-behavior-per-event
require_jq() {
  command -v jq >/dev/null 2>&1 && return 0
  echo "git-workflow: jq가 없어 브랜치 보호 규칙을 검사할 수 없으므로 차단합니다. jq를 설치하세요 (https://jqlang.org/download/)." >&2
  exit 2
}

# load_profile <레포 루트>
# PROTECTED(배열), INTEGRATION_PATTERN, ALLOW_PATHS(배열)를 채운다. 프로필이 깨졌으면 deny.
load_profile() {
  local root="$1" file="$1/.claude/repo-profile.json" line
  PROTECTED=()
  ALLOW_PATHS=()
  INTEGRATION_PATTERN=""
  PROFILE_FILE="$file"

  if [ ! -f "$file" ]; then
    PROTECTED=(main master)
    return 0
  fi

  if ! jq -e '
      (.git // {}) as $g
      | ($g | type == "object")
      and (($g.protectedBranches // []) | type == "array" and all(type == "string"))
      and (($g.integrationBranchPattern // "") | type == "string")
      and (($g.integrationEditAllowPaths // []) | type == "array" and all(type == "string"))
    ' "$file" >/dev/null 2>&1; then
    deny "레포 프로필을 읽을 수 없어 차단합니다: ${file}

JSON 문법과 \"git\" 절의 형식을 확인하세요.
  protectedBranches: 문자열 배열
  integrationBranchPattern: 문자열(정규식)
  integrationEditAllowPaths: 문자열 배열"
  fi

  while IFS= read -r line; do PROTECTED+=("$line"); done \
    < <(jq -r '(.git.protectedBranches // ["main", "master"])[]' "$file")
  while IFS= read -r line; do [ -n "$line" ] && ALLOW_PATHS+=("$line"); done \
    < <(jq -r '(.git.integrationEditAllowPaths // [])[]' "$file")
  INTEGRATION_PATTERN="$(jq -r '.git.integrationBranchPattern // ""' "$file")"

  if [ -n "$INTEGRATION_PATTERN" ]; then
    # grep -E 종료 코드 2 = 정규식 오류
    printf '' | grep -qE "$INTEGRATION_PATTERN" 2>/dev/null
    if [ $? -eq 2 ]; then
      deny "레포 프로필의 integrationBranchPattern이 올바른 정규식이 아니어서 차단합니다: ${INTEGRATION_PATTERN}
파일: ${file}"
    fi
  fi
}

# is_protected <브랜치>
is_protected() {
  local b
  for b in ${PROTECTED[@]+"${PROTECTED[@]}"}; do
    [ "$1" = "$b" ] && return 0
  done
  return 1
}

# 보호 브랜치 이름들을 grep -E 대안식으로: (main|master)
# git 브랜치 이름에는 ? * [ \ ^ ~ : 와 공백을 쓸 수 없으므로 나머지 특수문자만 escape한다.
# https://git-scm.com/docs/git-check-ref-format
protected_regex() {
  local b out=""
  for b in ${PROTECTED[@]+"${PROTECTED[@]}"}; do
    b="$(printf '%s' "$b" | sed 's/[.+(){}|$]/\\&/g')"
    out="${out:+$out|}$b"
  done
  printf '(%s)' "$out"
}

# 새 브랜치의 분기 원점 안내용: origin/HEAD가 가리키는 브랜치, 없으면 첫 보호 브랜치
default_base() {
  local root="$1" ref
  ref="$(git -C "$root" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null)"
  if [ -n "$ref" ]; then
    printf '%s' "$ref"
  else
    printf 'origin/%s' "${PROTECTED[0]:-main}"
  fi
}
