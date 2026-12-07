# ai-dotfiles

AI 에이전트·스킬·지침을 모아 두고, 레포마다 필요한 것만 골라 쓰는 저장소다.
저장소 전체가 Claude Code 플러그인 마켓플레이스로 동작한다.

## 원칙

- **레포에 종속되지 않는다.** 플러그인에는 특정 서비스의 경로·명령·브랜치 이름·지표를 넣지 않는다.
- **레포마다 다른 사실은 각 레포의 프로필에 둔다.** 플러그인은 프로필을 읽어 동작하고, 프로필이 없으면 기본값(git 히스토리 등)으로 동작한다.
- **공개 저장소다.** 서비스 내부 정보나 비밀값은 올리지 않는다.

## 구조

```text
ai-dotfiles/
├── .claude-plugin/marketplace.json   마켓플레이스 정의
├── plugins/
│   ├── agent-org/                    멀티 세션 운영 키트
│   └── git-workflow/                 브랜치 규칙 훅
├── tests/                            플러그인 테스트 (설치 대상 아님)
├── docs/                             설계 문서 (결정과 근거)
└── guidelines/                       아직 플러그인으로 묶지 않은 지침
```

## 설치

```bash
# Claude Code 세션 안에서
/plugin marketplace add jsg3121/ai-dotfiles
/plugin install agent-org@ai-dotfiles
```

셸에서는 `claude plugin install agent-org@ai-dotfiles --scope project`처럼 설치 범위를 지정할 수 있다.
서드파티 마켓플레이스는 자동 업데이트가 기본으로 꺼져 있으므로, 갱신은 `/plugin marketplace update ai-dotfiles`로 한다.

## 플러그인 목록

| 플러그인 | 상태 | 설명 |
| --- | --- | --- |
| `agent-org` | 작성 중 | 리드 세션·작업 세션·검토 라인으로 구성한 멀티 세션 운영 키트 |
| `git-workflow` | 작성 중 | 보호 브랜치 편집·push와 통합 브랜치 편집을 훅으로 차단하는 브랜치 규칙 키트 |

## agent-org

설계와 결정 근거는 [docs/agent-org-design.md](docs/agent-org-design.md)에 있다.

### CTO 리뷰어 (`agent-org:cto-reviewer`)

기술 관점의 중립 판정 에이전트다. 도구는 `Read, Grep, Glob, WebFetch, WebSearch`뿐이고(쓰기·Bash 없음), 판정(승인 / 조건부 승인 / 반려)과 근거만 낸다.
기술 판단은 학습된 기억이 아니라 레포의 실제 코드와 공식 문서로 확인한 근거로만 한다(근거 규칙).
git 명령을 직접 실행하지 못하므로, 호출하기 전에 아래 스크립트로 검토 자료를 만들어 넘긴다.

```bash
# 1. 검토 자료 만들기 (플러그인의 bin/은 Bash 도구의 PATH에 들어간다)
agent-org-review-pack --base main --head feature/x --pr 12 --log test.log
# → <레포 루트>/.agent-org/review/

# 2. 리뷰어 호출: 검토 시점과 자료 경로만 넘긴다. 호출자의 판단은 넣지 않는다.
#    검토 시점: 통합
#    검토 자료 경로: <레포 루트>/.agent-org/review/
```

| 옵션 | 내용 |
| --- | --- |
| `--base <ref>` | 비교 기준. 필수 |
| `--head <ref>` | 검토 대상. 생략하면 기획 시점으로 보고 diff 없이 base 히스토리만 담는다 |
| `--pr <번호>` | PR 제목·본문 (gh 필요) |
| `--doc <경로>` | 기획서 등 대상 문서 |
| `--log <경로>` | 테스트·빌드 로그. 여러 번 줄 수 있다 |

- 자료는 `.agent-org/review/` 한 곳에 저장하고, 실행할 때마다 덮어쓴다. `.agent-org/`는 스스로 git에서 무시되므로 레포의 `.gitignore`를 고칠 필요가 없다.
- 커밋된 내용만 담는다.
- 한 체크아웃에서 검토는 한 번에 하나만 돌린다.

### 웹 문서 조회 허용 (`settings/web-docs.json`)

WebSearch와, 목록 밖 도메인의 WebFetch는 승인이 필요하다. 무인 실행(`claude -p`)에서는 승인이 필요한 호출이 거부되어 리뷰어가 문서를 확인하지 못한다.
플러그인은 권한 규칙을 스스로 적용할 수 없으므로, [`plugins/agent-org/settings/web-docs.json`](plugins/agent-org/settings/web-docs.json)을 다음 중 한 방법으로 적용한다.
이 파일에는 `WebSearch`와 주요 기술 문서 도메인(언어·프레임워크·레지스트리·인프라·표준 문서, github.com)의 `WebFetch` 허용 규칙이 들어 있다.

```bash
# 한 세션에만 적용 (리드가 무인 세션을 띄울 때)
claude -p --settings <이 저장소>/plugins/agent-org/settings/web-docs.json "..."
```

- 항상 적용하려면 파일의 `permissions.allow` 항목을 `~/.claude/settings.json`(모든 레포) 또는 대상 레포의 `.claude/settings.json`에 옮겨 넣는다. 여러 설정 파일의 `permissions.allow`는 합쳐진다.
- 서브에이전트는 부모 세션의 권한 규칙을 따르므로, 리드 세션에 적용하면 리뷰어에도 적용된다.
- `github.com`, `raw.githubusercontent.com`은 누구나 내용을 올릴 수 있는 도메인이다. 이슈·릴리스 노트·의존성 소스를 확인하려고 넣었다. 원하지 않으면 빼고 쓴다.

## git-workflow

브랜치 규칙을 지시문이 아니라 훅으로 강제한다. 설계와 원본(poke-korea)과의 차이는 [docs/agent-org-design.md 9-1절](docs/agent-org-design.md)에 있다.

| 훅 | 대상 도구 | 차단하는 것 |
| --- | --- | --- |
| `guard-edit.sh` | Write, Edit, MultiEdit, NotebookEdit | 보호 브랜치에서의 편집, 통합 브랜치에서의 편집(예외 경로 제외) |
| `guard-push.sh` | Bash | 보호 브랜치로 향하는 push: 직접 지정, refspec, `--all`/`--mirror`, upstream이 보호 브랜치인 작업 브랜치, 현재 브랜치가 보호 브랜치 |

- 서브에이전트의 도구 호출에도 적용된다.
- 차단 메시지에 교정 명령이 함께 나온다. 우회하지 말고 안내대로 브랜치를 정상화한다.
- jq와 Claude Code v2.1.295 이상이 필요하다(`onFailure` 필드).
- 판단할 수 없으면 막는다. jq가 없거나, 프로필이 깨졌거나, 훅 스크립트가 실패하면 차단한다. push 훅은 모든 Bash 호출에서 돌므로, 스크립트가 깨지면 Bash 전체가 막힌다.

### 설정: `.claude/repo-profile.json`

프로필이 없으면 `main`, `master`만 보호한다. 레포마다 다르게 하려면 레포 루트의 `.claude/repo-profile.json`에 `git` 절을 둔다.

```json
{
  "git": {
    "protectedBranches": ["main"],
    "integrationBranchPattern": "^feature/[0-9]+\\.[0-9]+\\.[0-9]+$",
    "integrationEditAllowPaths": ["e2e/"]
  }
}
```

| 키 | 의미 | 없을 때 |
| --- | --- | --- |
| `protectedBranches` | 편집과 push를 모두 차단할 브랜치 | `["main", "master"]` |
| `integrationBranchPattern` | 편집만 차단할 통합 브랜치의 정규식 | 규칙 없음 |
| `integrationEditAllowPaths` | 통합 브랜치에서도 편집을 허용할 경로 | 없음 |

### 한계

- Bash로 하는 파일 수정(`sed -i`, 리다이렉트)은 막지 못한다.
- push는 명령 문자열로 판별하므로 git alias, 스크립트 파일 안의 push, 변수로 조립한 명령은 잡지 못한다. 원격 저장소의 브랜치 보호를 함께 쓴다.

### 테스트

```bash
bash tests/git-workflow/run.sh
```
