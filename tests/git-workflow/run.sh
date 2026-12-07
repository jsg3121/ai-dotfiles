#!/usr/bin/env bash
# git-workflow 훅 테스트. 임시 저장소를 만들고 훅에 PreToolUse 입력 JSON을 넣어
# 차단(deny) / 통과(allow) / 판단 불가 차단(exit 2)을 확인한다.
#
# 사용법: bash tests/git-workflow/run.sh
#   훅은 HOOK_BASH(기본 /bin/bash = macOS 기본 bash 3.2)로 실행한다. 예: HOOK_BASH=$(command -v bash)

set -u

here="$(cd "$(dirname "$0")" && pwd)"
hooks="$(cd "$here/../../plugins/git-workflow/hooks" && pwd)"
HOOK_BASH="${HOOK_BASH:-/bin/bash}"
EDIT="$hooks/guard-edit.sh"
PUSH="$hooks/guard-push.sh"

tmp="$(mktemp -d)"
tmp="$(cd "$tmp" && pwd -P)"
trap 'rm -rf "$tmp"' EXIT

pass=0
fail=0

# result <hook> <json> [PATH]: allow | deny | exit2 | error
result() {
  local out code
  if [ -n "${3:-}" ]; then
    out="$(printf '%s' "$2" | PATH="$3" "$HOOK_BASH" "$1" 2>/dev/null)"; code=$?
  else
    out="$(printf '%s' "$2" | "$HOOK_BASH" "$1" 2>/dev/null)"; code=$?
  fi
  if [ $code -eq 2 ]; then echo exit2
  elif [ $code -ne 0 ]; then echo "error($code)"
  elif [ -z "$out" ]; then echo allow
  elif printf '%s' "$out" | jq -e '.hookSpecificOutput.permissionDecision == "deny"' >/dev/null 2>&1; then echo deny
  else echo "unknown"
  fi
}

check() {
  local expected="$1" desc="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then
    pass=$((pass + 1)); printf '  ok    %-6s %s\n' "$actual" "$desc"
  else
    fail=$((fail + 1)); printf '  FAIL  기대 %s, 실제 %s: %s\n' "$expected" "$actual" "$desc"
  fi
}

edit_json() { jq -n --arg f "$1" --arg c "${2:-$R}" --arg t "${3:-Edit}" '{tool_name:$t, tool_input:{file_path:$f}, cwd:$c}'; }
push_json() { jq -n --arg cmd "$1" --arg c "${2:-$R}" '{tool_name:"Bash", tool_input:{command:$cmd}, cwd:$c}'; }
sw() { git -C "$R" switch -q "$1"; }
profile() { mkdir -p "$R/.claude"; printf '%s\n' "$1" > "$R/.claude/repo-profile.json"; }
noprofile() { rm -f "$R/.claude/repo-profile.json"; }

# ---- 준비: 저장소, 원격, 브랜치 ----
R="$tmp/repo"
git init -q -b main "$R"
git -C "$R" config user.email t@example.com
git -C "$R" config user.name t
echo a > "$R/a.txt"
git -C "$R" add a.txt
git -C "$R" commit -q -m init
git init -q --bare "$tmp/origin.git"
git -C "$R" remote add origin "$tmp/origin.git"
git -C "$R" push -q origin main 2>/dev/null
git -C "$R" fetch -q origin
git -C "$R" branch feature/x
git -C "$R" branch --track feature/up origin/main >/dev/null
git -C "$R" branch develop
git -C "$R" branch master
git -C "$R" branch feature/1.2.3
git -C "$R" branch feature/1.2.3-topic
mkdir -p "$tmp/outside"

echo "== guard-edit"
noprofile
sw main
check deny  "main에서 기존 파일 편집"                 "$(result "$EDIT" "$(edit_json "$R/a.txt")")"
check deny  "main에서 새 디렉터리에 새 파일 작성"      "$(result "$EDIT" "$(edit_json "$R/new/dir/b.txt" "$R" Write)")"
check deny  "main에서 NotebookEdit (notebook_path)"    "$(result "$EDIT" "$(jq -n --arg f "$R/n.ipynb" '{tool_name:"NotebookEdit", tool_input:{notebook_path:$f}}')")"
check deny  "main에서 상대 경로 (cwd 기준)"            "$(result "$EDIT" "$(edit_json "a.txt")")"
check allow "저장소 밖 파일"                           "$(result "$EDIT" "$(edit_json "$tmp/outside/c.txt")")"
sw master
check deny  "프로필 없음: master도 보호"               "$(result "$EDIT" "$(edit_json "$R/a.txt")")"
sw feature/x
check allow "작업 브랜치에서 편집"                     "$(result "$EDIT" "$(edit_json "$R/a.txt")")"
git -C "$R" switch -q --detach
check allow "detached HEAD"                            "$(result "$EDIT" "$(edit_json "$R/a.txt")")"

# worktree: 세션 위치(cwd)는 작업 브랜치, 편집 대상은 main worktree
sw feature/x
git -C "$R" worktree add -q "$tmp/wt-main" main 2>/dev/null
check deny  "worktree: 대상 파일이 main worktree"      "$(result "$EDIT" "$(edit_json "$tmp/wt-main/a.txt" "$R")")"
check allow "worktree: 대상 파일이 작업 브랜치"        "$(result "$EDIT" "$(edit_json "$R/a.txt" "$tmp/wt-main")")"
git -C "$R" worktree remove --force "$tmp/wt-main"

profile '{"git":{"protectedBranches":["develop"]}}'
sw main
check allow "프로필 protectedBranches=[develop]: main은 허용" "$(result "$EDIT" "$(edit_json "$R/a.txt")")"
sw develop
check deny  "프로필 protectedBranches=[develop]: develop 차단" "$(result "$EDIT" "$(edit_json "$R/a.txt")")"

profile '{"git":{"integrationBranchPattern":"^feature/[0-9]+\\.[0-9]+\\.[0-9]+$","integrationEditAllowPaths":["e2e/","test-results"]}}'
sw feature/1.2.3
check deny  "통합 브랜치에서 편집"                     "$(result "$EDIT" "$(edit_json "$R/a.txt")")"
check allow "통합 브랜치: 예외 경로 e2e/"              "$(result "$EDIT" "$(edit_json "$R/e2e/x.spec.ts" "$R" Write)")"
check allow "통합 브랜치: 예외 경로 test-results(슬래시 없이 적음)" "$(result "$EDIT" "$(edit_json "$R/test-results/r.json" "$R" Write)")"
check deny  "통합 브랜치: 비슷한 이름 e2e-other/"      "$(result "$EDIT" "$(edit_json "$R/e2e-other/x.ts" "$R" Write)")"
sw feature/1.2.3-topic
check allow "통합 브랜치의 작업 브랜치"                "$(result "$EDIT" "$(edit_json "$R/a.txt")")"
sw main
check deny  "통합 규칙이 있어도 main은 기본 보호"      "$(result "$EDIT" "$(edit_json "$R/a.txt")")"

sw feature/x
profile '{"git": '
check deny  "프로필 JSON 깨짐 → 차단"                  "$(result "$EDIT" "$(edit_json "$R/a.txt")")"
profile '{"git":{"protectedBranches":"main"}}'
check deny  "프로필 형식 오류(문자열) → 차단"          "$(result "$EDIT" "$(edit_json "$R/a.txt")")"
profile '{"git":{"integrationBranchPattern":"(["}}'
check deny  "통합 브랜치 정규식 오류 → 차단"           "$(result "$EDIT" "$(edit_json "$R/a.txt")")"
noprofile

echo "== guard-push"
sw feature/x
check deny  "git push origin main"                     "$(result "$PUSH" "$(push_json "git push origin main")")"
check deny  "git push origin +main"                    "$(result "$PUSH" "$(push_json "git push origin +main")")"
check deny  "git push origin refs/heads/main"          "$(result "$PUSH" "$(push_json "git push origin refs/heads/main")")"
check deny  "git push origin HEAD:main"                "$(result "$PUSH" "$(push_json "git push origin HEAD:main")")"
check deny  "git push origin feature/x:refs/heads/main" "$(result "$PUSH" "$(push_json "git push origin feature/x:refs/heads/main")")"
check deny  "git push origin :main (삭제)"             "$(result "$PUSH" "$(push_json "git push origin :main")")"
check deny  "git push origin --delete main"            "$(result "$PUSH" "$(push_json "git push origin --delete main")")"
check deny  "git push --all origin"                    "$(result "$PUSH" "$(push_json "git push --all origin")")"
check deny  "git push --mirror"                        "$(result "$PUSH" "$(push_json "git push --mirror")")"
check deny  "ls && git push origin master"             "$(result "$PUSH" "$(push_json "ls && git push origin master")")"
check deny  "git -C 경로 push origin main"             "$(result "$PUSH" "$(push_json "git -C /x push origin main")")"
# 리뷰에서 찾은 우회 형태: 브랜치 이름 뒤의 ; & ) " 와 괄호·따옴표·줄바꿈
check deny  "git push origin HEAD:main; git status"    "$(result "$PUSH" "$(push_json "git push origin HEAD:main; git status")")"
check deny  "git push origin main&& echo ok"           "$(result "$PUSH" "$(push_json "git push origin main&& echo ok")")"
check deny  "(git push origin HEAD:main)"              "$(result "$PUSH" "$(push_json "(git push origin HEAD:main)")")"
check deny  "bash -c \"git push origin main\""         "$(result "$PUSH" "$(push_json 'bash -c "git push origin main"')")"
check deny  "git push origin \"main\""                 "$(result "$PUSH" "$(push_json 'git push origin "main"')")"
check deny  "\$(git push origin main)"                 "$(result "$PUSH" "$(push_json '$(git push origin main)')")"
check deny  "git push --all;"                          "$(result "$PUSH" "$(push_json "git push --all;")")"
check deny  "줄 이음: git push \\ + 줄바꿈 + origin main" "$(result "$PUSH" "$(push_json "git push \\
  origin main")")"
check deny  "여러 줄: echo a + 줄바꿈 + git push origin main" "$(result "$PUSH" "$(push_json "echo a
git push origin main")")"
check deny  "git -C a stash push && git -C a push origin main" "$(result "$PUSH" "$(push_json "git -C a stash push && git -C a push origin main")")"
check deny  "git --no-pager push origin main"          "$(result "$PUSH" "$(push_json "git --no-pager push origin main")")"
check allow "git push -u origin feature/x"             "$(result "$PUSH" "$(push_json "git push -u origin feature/x")")"
check allow "git push origin feature/main-fix"         "$(result "$PUSH" "$(push_json "git push origin feature/main-fix")")"
check allow "git push origin feature/main-fix; ls"     "$(result "$PUSH" "$(push_json "git push origin feature/main-fix; ls")")"
check allow "git stash push -u -m wip"                 "$(result "$PUSH" "$(push_json "git stash push -u -m wip")")"
check allow "git -C a stash push -m wip"               "$(result "$PUSH" "$(push_json "git -C a stash push -m wip")")"
check allow "echo \"main\" (push 없음)"                "$(result "$PUSH" "$(push_json 'echo "main"; git log')")"
check allow "push가 없는 명령"                         "$(result "$PUSH" "$(push_json "echo main && git status")")"
sw feature/up
check deny  "upstream이 origin/main인 작업 브랜치에서 git push" "$(result "$PUSH" "$(push_json "git push")")"
sw main
check deny  "main에서 다른 브랜치 push"                "$(result "$PUSH" "$(push_json "git push origin feature/x")")"
check deny  "저장소 밖 cwd에서 git push origin main"   "$(result "$PUSH" "$(push_json "git push origin main" "$tmp/outside")")"

profile '{"git":{"protectedBranches":["develop"]}}'
sw feature/x
check allow "프로필 protectedBranches=[develop]: push origin main 허용" "$(result "$PUSH" "$(push_json "git push origin main")")"
check deny  "프로필 protectedBranches=[develop]: push origin develop 차단" "$(result "$PUSH" "$(push_json "git push origin develop")")"
profile '{"git":{"protectedBranches":[]}}'
check allow "프로필 protectedBranches=[]: 검사 안 함"  "$(result "$PUSH" "$(push_json "git push origin main")")"
profile '{"git": '
check deny  "프로필 JSON 깨짐 + push → 차단"           "$(result "$PUSH" "$(push_json "git push origin feature/x")")"
check allow "프로필 JSON 깨짐 + push 아닌 명령 → 통과" "$(result "$PUSH" "$(push_json "ls")")"
noprofile

echo "== jq 없음"
nojq="$tmp/nojq-bin"
mkdir -p "$nojq"
for t in git dirname cat grep sed mktemp; do ln -s "$(command -v "$t")" "$nojq/$t"; done
check exit2 "편집 훅: jq 없음 → 차단(exit 2)"           "$(result "$EDIT" "$(edit_json "$R/a.txt")" "$nojq")"
check exit2 "push 훅: jq 없음 + push → 차단(exit 2)"    "$(result "$PUSH" "$(push_json "git push origin feature/x")" "$nojq")"
check allow "push 훅: jq 없음 + push 아닌 명령 → 통과"  "$(result "$PUSH" "$(push_json "ls -la")" "$nojq")"

echo
echo "통과 $pass, 실패 $fail"
[ $fail -eq 0 ]
