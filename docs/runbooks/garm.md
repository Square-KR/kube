# GitHub Actions 러너 운영과 복구

마지막 검증일은 2026-12-24다. GARM `v0.2.2`의 검증 범위는 [E6 스팟 두 대 동시 실행](https://github.com/Square-KR/domain-backend/actions/runs/51513863554)과 [HNU와 스팟의 브라우저 검사](https://github.com/Square-KR/domain-frontend/actions/runs/51516149804)다. E5 실전 전환과 온디맨드 기동은 미검증이다.

## 목적과 범위

| 작업 | GitHub 배정 | 실행 위치 |
|---|---|---|
| 백엔드 검사와 프런트 검사 | `square-ci` 라벨 | HNU 한 자리와 OCI 스팟 최대 다섯 대 |
| 이미지 게시와 배포 요청 | `square-deploy` 그룹 | HNU 전용 한 자리 |

검사가 60초 대기하면 GARM이 스팟 생성을 시도한다. GitHub가 작업을 배정하므로 HNU 우선 순서를 보장하지 않는다. 스팟은 AMD64, 2 OCPU, 메모리 12GB다. 공급자는 E6.Flex의 재고가 부족할 때 E5.Flex를 요청한다. 작업이 끝나면 일회용 VM과 부트 볼륨을 삭제한다.

## 사전 조건

- GitHub 조직 러너 설정, OKE의 `garm` 네임스페이스, OCI CI 구획을 확인할 권한이 필요하다.
- 관리 API는 Pod 내부의 `127.0.0.1:9997`에서만 수신한다. 관리자 암호는 SSM의 `/infrastructure/garm/admin-password`에서 관리한다.

## 절차

### 1. 배정과 비용 확인

1. 백엔드 `deploy.yml`의 검사 라벨과 프런트 `CI_RUNNER` 값이 `square-ci`인지 확인한다. 프런트 변수를 지우면 검사에 `ubuntu-latest`를 사용한다.
2. `square-deploy`는 두 저장소의 `main`에 있는 백엔드 `deploy.yml`과 프런트 `verify.yml`에만 허용한다. HNU에서 검사 계정 `github-runner`와 배포 계정 `github-deploy`의 Rootless Docker 소켓을 분리한다.
3. 아래 명령으로 컨트롤러와 설정 동기화를 확인한다. 포트 전달을 유지하고 다른 터미널에서 인증한 CLI로 `garm-cli pool list`를 실행한다.

```bash
kubectl -n garm get pods
kubectl -n garm get externalsecret garm-config garm-webhook
kubectl -n garm port-forward deployment/garm 9997:9997
```

4. 조직 풀의 라벨과 `min_idle_runners=0`, `max_runners=5`를 확인한다. SSM의 `/infrastructure/garm/oci.toml`에서 `allow_on_demand = false`를 유지한다. 월 4, 8, 16 SGD 경보는 지출을 차단하지 않는다.

### 2. 확장 중단과 재개

1. 검사 대기 시간이 늘어날 수 있다. 대상 풀 ID를 확인하고 `garm-cli pool update <POOL_ID> --enabled=false`로 신규 확장을 중단한다.
2. 실행 중인 작업이 끝나면 아래 검증 절차로 잔여 자원을 확인한다. 종료 중인 VM은 풀 목록에서 먼저 사라질 수 있다.
3. 재개 전에 라벨, 최대 대수와 온디맨드 설정을 확인한다. `garm-cli pool update <POOL_ID> --enabled=true`로 확장을 재개한다.

### 3. 컨트롤러 재구성

1. [전용 PostgreSQL DB와 역할](postgresql-service-db.md)을 준비한다. SSM의 `/infrastructure/garm/`에 `config.toml`, `oci.toml`, `oci.pem`을 SecureString으로 보관한다. DB 연결에 TLS를 요구한다.
2. [GARM 애플리케이션](../../system/garm/application.yaml)을 ArgoCD에서 수동 동기화한다. 컨트롤러는 한 개만 실행한다. 새 DB에서만 외부 웹훅을 연결하기 전에 `garm-cli init --name square-ci --url http://127.0.0.1:9997`을 실행한다.
3. `garm-cli controller update --minimum-job-age-backoff 60`으로 확장 대기를 설정한다. GitHub App은 두 비공개 저장소에만 설치한다. 조직 러너 관리 권한은 조직 전체에 적용된다.
4. SSM의 `webhook.conf`에 컨트롤러 ID를 포함한 루프백 주소로 전달하는 `proxy_pass` 지시문을 넣는다. 외부에는 `POST /webhooks/github`만 열고 두 저장소의 `workflow_job` 이벤트를 구독한다.
5. [러너 이미지와 설치 스크립트](../../terraform/ci-image/README.md)를 준비한다. OKE 워커를 교체하면 Terraform의 송신 허용 목록과 풀의 내부 호스트 주소를 함께 갱신한다. Pod가 있는 노드에서 메타데이터와 콜백의 TLS 연결을 확인한다.

## 검증

- GitHub 작업의 `runner_name`을 GARM 인스턴스와 대조한다. 작업 종료 10분 뒤 GitHub 등록, GARM 인스턴스, OCI VM과 부트 볼륨을 확인한다. 삭제 전 컨트롤러 이름, 풀과 생성 시도 태그를 대조한다.
- 잘못된 서명의 웹훅을 거부하는지 확인한다. 프록시 인증서 만료일을 확인한다.
- 권한 변경 전에는 저장소 쓰기 권한자가 워크플로에서 `KUBE_DISPATCH_TOKEN`을 참조할 수 있다는 점을 검토한다. 배포 그룹은 작업 배정만 제한한다. HNU의 러너별 방화벽은 Tailscale 송신만 차단한다.

## 롤백

관리용 Mac의 GitHub App 키는 `~/.config/garm/square-kr-garm.pem`에 있다. `~/.local/share/garm-backups/20261224/sqlite.tar`는 풀 생성 전 백업이다. 현재 운영 DB 복구에 사용하지 않는다.

풀을 중단한 뒤에도 신규 생성을 막아야 하면 [이미지 사용 권한](../../terraform/ci-image/README.md)을 회수한다. DB 복구는 미검증이다. 컨트롤러를 정지하고 전용 PostgreSQL 백업과 같은 시점의 SSM 설정을 복원한다. 기존 DB 암호화 키를 유지한다. 재기동 후 컨트롤러 ID, 조직 연결, 자격 증명과 풀을 확인하고 웹훅을 다시 연결한다.
