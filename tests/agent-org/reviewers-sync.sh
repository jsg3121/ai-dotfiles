#!/usr/bin/env bash
# 관점별 리뷰어 정의(agents/review/*.md)의 공통 절이 네 파일에서 같은지 확인한다.
# 공통 규칙을 한 파일에서만 고치면 리뷰어마다 규칙이 달라지므로, 함께 고쳤는지 검사한다.
#
# 사용법: bash tests/agent-org/reviewers-sync.sh

set -u

here="$(cd "$(dirname "$0")" && pwd)"
dir="$(cd "$here/../../plugins/agent-org/agents/review" && pwd)"
files=("$dir/security.md" "$dir/correctness.md" "$dir/performance.md" "$dir/simplicity.md")
sections=("역할" "입력" "검토 자료 읽는 법" "신뢰 경계" "근거 규칙" "심각도")

# section <파일> <제목>: "## 제목" 줄부터 다음 "## " 줄 전까지
section() {
  awk -v h="## $2" '
    $0 == h { on = 1; print; next }
    on && /^## / { exit }
    on { print }
  ' "$1"
}

pass=0
fail=0
for s in "${sections[@]}"; do
  ref="$(section "${files[0]}" "$s")"
  if [ -z "$ref" ]; then
    fail=$((fail + 1)); printf '  FAIL  %s: security.md에 절이 없음\n' "$s"; continue
  fi
  ok=1
  for f in "${files[@]:1}"; do
    if [ "$(section "$f" "$s")" != "$ref" ]; then
      ok=0; printf '  FAIL  %s: %s가 security.md와 다름\n' "$s" "$(basename "$f")"
    fi
  done
  if [ $ok -eq 1 ]; then pass=$((pass + 1)); printf '  ok    %s\n' "$s"; else fail=$((fail + 1)); fi
done

echo
echo "통과 $pass, 실패 $fail"
[ $fail -eq 0 ]
