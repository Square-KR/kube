# 문서 안내

## 문서 위치

| 문서 | 모드 | 내용 |
|---|---|---|
| [README](../README.md) | reference | 현재 구성, PostgreSQL 적용 구성, 운영 접속 방법 |
| [AGENTS.md](../AGENTS.md) | reference | 검사로 막을 수 없는 규칙, 운영 가드레일, Git 밖 작업이 따르는 변경 |
| [백업과 복구](backup-and-recovery.md) | explanation | Terraform과 수동 구성의 경계, PostgreSQL 백업 정책, 패치 시간대 |
| [공개 서비스의 CloudFront 구성](cloudfront-migration.md) | explanation | 프로젝트별 캐시, 배포별 웹 ACL, 원본 인증과 관리 범위 |
| [CloudFront 정책 변경과 복구](runbooks/cloudfront.md) | how-to | 프로젝트 설정 변경, AWS 반영 확인, 장애 복구와 권한 갱신 |
| [새 클러스터 구축 런북](runbooks/new-cluster.md) | how-to | OCI 인프라 생성부터 GitOps 부트스트랩과 DNS 변경까지 |
| [서비스 시크릿 등록 런북](runbooks/service-secrets.md) | how-to | `.env`를 SSM SecureString으로 올리기 |
| [PostgreSQL 설치 런북](runbooks/postgresql-install.md) | how-to | PostgreSQL 설치, 튜닝, 관리자 역할, Datadog DBM 역할, Tailscale, Datadog 호스트 Agent |
| [서비스 DB 추가 런북](runbooks/postgresql-service-db.md) | how-to | 서비스 역할과 DB 생성, SSM, Datadog 설정 |
| [PostgreSQL 백업과 복원 런북](runbooks/postgresql-backup.md) | how-to | 백업 내용 검증, 논리 백업, 운영 볼륨 복원 |
| [GitHub Actions 러너 운영과 복구](runbooks/garm.md) | how-to | HNU 작업 배정, GARM 스팟 확장 중단과 재개, 컨트롤러 복구 |
| [OKE 업그레이드 런북](runbooks/oke-upgrade.md) | how-to | OKE 제어 플레인과 워커 업그레이드 |
| [서비스 제거 런북](runbooks/remove-service.md) | how-to | 서비스 환경 하나와 남은 리소스, 외부 자원 삭제 |
| [backlog](backlog.md) | reference | 남은 일 |
| [장애와 작업 기록](incidents/) | 기록 | 날짜별 장애 대응과 작업 기록 |

## 문서 종류와 템플릿

| 종류 | 모드 | 위치 | 템플릿 | 쓰는 경우 |
|---|---|---|---|---|
| 런북 | how-to | `docs/runbooks/{주제}.md` | [런북 템플릿](templates/runbook.md) | 다시 수행할 운영 절차 |
| 기록 | 기록 | `docs/incidents/YYYY-MM-DD-{주제}.md` | [기록 템플릿](templates/record.md) | 장애 대응, 업그레이드나 이전처럼 한 번 수행한 작업 |
| 남은 일 | reference | `docs/backlog.md` | 문서 안의 표 | 기록이나 작업 중에 생긴 후속 작업 |

모드는 [Diátaxis](https://diataxis.fr/)의 분류를 따른다. 문서 하나에는 모드 하나만 쓴다. 두 모드가 섞이면 문서를 나누고 서로 링크한다.

| 모드 | 담는 것 |
|---|---|
| reference | 찾아보는 사실. 현재 구성, 규칙, 표처럼 설명 없이 건조하게 쓴다 |
| how-to | 목표 하나를 이루는 절차. 독자가 기본 지식을 갖췄다고 보고 행동만 쓴다 |
| explanation | 설계 이유, 제약, 고르지 않은 대안. 의견은 이 모드에만 쓴다 |
| 기록 | 한 번 일어난 장애나 작업에서 그날 확인한 사실 |

## 작성 규칙

문서, PR 본문, 커밋 메시지는 pstack 플러그인의 technical-writing 스킬과 unslop 스킬을 따른다. 이 절이나 템플릿이 두 스킬과 충돌하면 스킬을 따른다. 스킬 파일은 저장소 밖의 플러그인 캐시에 있어 링크할 수 없다. 그래서 핵심 규칙을 아래 절에 한국어로 적는다.

### 문장

- 한국어 평서문으로 쓴다. PR 본문은 리뷰어가 읽는 글이므로 존댓말로 쓴다.
- 한 문장에는 생각 하나만 담는다. 지시는 한 문장에 하나만 둔다.
- 행위자를 주어로 쓴다. 피동형은 행위자를 모르거나 중요하지 않을 때만 쓴다.
- 파일, 명령, 플래그, 리소스는 실제 이름을 코드 글꼴로 쓴다. 같은 대상은 문서 전체에서 한 이름으로 부른다.
- 막연한 표현 대신 숫자와 동작을 쓴다. "문제가 생길 수 있다"가 아니라 "Rollout이 다시 배포된다"처럼 쓴다.
- 링크 텍스트는 링크가 가는 곳을 말한다. 날짜만 적은 `[2026-11-19 기록]` 대신 기록의 제목을 쓴다.
- 날짜는 연도를 붙여 `YYYY-MM-DD`로 쓴다.
- ArgoCD는 붙여 쓴다.

### 기호

[`scripts/lint-docs.py`](../scripts/lint-docs.py)가 다음 표기를 찾아 건수를 보고한다. 기호를 다른 기호로 바꾸지 말고 문장을 고쳐서 없앤다.

- 이모지
- em dash, en dash, 대시로 쓴 하이픈
- 화살표
- 단어를 잇는 가운뎃점과 빗금. 나열은 쉼표나 "와", "또는"으로 쓴다.
- 세미콜론. 문장을 나눈다.
- 굵은 라벨 뒤의 콜론과 문장 중간의 콜론. 콜론은 목록이나 예시 앞에만 쓴다.
- "그 밖의 것"을 뜻하는 `등`. 해당하는 것을 모두 쓰거나 범위를 말한다.
- 일을 작게 보이게 하는 말. `~하면 된다`, `간단히`, `쉽게`, `단순히`가 해당한다.

### 런북

- 절차는 명령으로 쓰고 어미는 "~한다"를 쓴다.
- 절차 안에는 과거형, 피동형, `~하면 된다`, 지난 작업 이야기를 쓰지 않는다. 지난 작업은 기록에 쓰고 링크한다.
- 조건과 경고는 그것이 적용되는 단계 앞에 쓴다.
- 실제로 수행해 보지 않은 절차는 "미검증"으로 표시한다.

### 기록

- 기록에는 그날 확인한 사실만 쓴다. 이후 상태 변화는 backlog와 런북에 반영한다.
- 기록은 사실 오류가 있을 때만 고친다.
- 2026-12-19까지의 기록은 내용을 고치지 않는다. 파일을 옮겨 링크가 깨질 때만 링크 경로를 고친다. lint는 이 기록의 문체를 검사하지 않고 링크만 검사한다.
- 남은 일은 기록에 목록으로 쌓지 않고 backlog에 등록한다. 끝난 항목은 backlog에서 지운다.

### 공통

- 템플릿의 절 순서를 지킨다. 해당하지 않는 절은 지운다. 기록의 요약, 조치, 검증 절은 지우지 않는다.
- 버전, 사양, 주소 같은 현재 값은 README "현재 구성"에만 쓴다. 다른 문서는 이곳을 링크한다.
- 비밀번호, 토큰, 개인 키 값은 쓰지 않는다. 저장 위치나 조회 명령만 쓴다.

### 커밋과 PR

- 커밋 메시지와 PR 제목은 `type(scope): subject` 형식으로 쓴다. PR 제목은 squash merge 커밋 제목이 된다.
- type은 `feat`, `fix`, `refactor`, `chore`, `docs`, `ci` 중 하나다. subject는 영어 소문자로 시작하는 요약이다.
- scope는 바꾼 최상위 디렉터리이고 생략할 수 있다. 값은 `terraform`, `system`, `networking`, `observability`, `projects`, `charts`, `bootstrap`, `scripts`, `docs`, `ci`, `github` 중 하나다. `pr-title` 워크플로가 이 목록으로 제목을 검사한다. 여러 디렉터리를 바꾸면 scope를 생략한다.
- 봇 커밋은 `chore(bot):`으로 시작한다.
- PR 본문은 [PR 템플릿](../.github/pull_request_template.md)의 절을 순서대로 쓰고 40줄을 넘기지 않는다. 로그, 실행 기록, 긴 표는 PR 댓글에 두고 링크한다.

### 검사

`scripts/lint-docs.py`는 git이 추적하는 모든 Markdown 파일을 검사하고, `validate` 워크플로가 push와 PR마다 실행한다. 워크플로는 `--strict`로 실행하므로 없는 링크 경로와 앵커, 문체 규칙 위반이 모두 오류로 실패한다. 동결 기록은 링크만 검사한다. `--strict` 없이 실행하면 문체 위반을 건수로만 보고하고, `--verbose`를 붙이면 위반마다 줄 번호를 출력한다.

```bash
scripts/lint-docs.py --verbose
```
