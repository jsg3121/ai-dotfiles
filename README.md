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
│   └── agent-org/                    멀티 세션 운영 키트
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
