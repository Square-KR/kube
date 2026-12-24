# GARM 검사 러너 준비와 복구

마지막 검증일은 2026-12-24이고, 대상은 GARM `v0.2.2` ARM64 이미지와 OCI 공급자의 목록 조회다. OKE에서 Pod 교체 후 조직 연결을 확인한다. 스팟 러너의 작업 배정은 별도로 검증한다.

## 목적과 범위

검사 작업만 일회용 VM에 배정한다. 이미지 게시와 운영 배포는 전용 고정 러너가 맡는다. [GARM 애플리케이션](../../system/garm/application.yaml)은 수동 동기화하며 SQLite를 사용하는 컨트롤러는 한 개만 실행한다.

## 사전 조건

- [검사 러너 이미지 준비](../../terraform/ci-image/README.md)에 따라 CI 구획, 예산, 이미지 권한을 확인한다. 이미지 승인 전에는 생성 권한을 주지 않는다.
- AWS SSM에 `/infrastructure/garm/` 아래 `config.toml`, `oci.toml`, `oci.pem`을 각각 SecureString으로 준비한다. 개인 키와 SQLite 암호는 Git에 올리지 않는다.
- 공급자 인터페이스는 `v0.1.0`을 사용한다. 개인 키 경로는 `/etc/garm/oci.pem`으로 정한다. 공급자 TOML 최상위에 `allow_on_demand = false`를 넣는다.

## 절차

### 1. 컨트롤러 준비

첫 동기화로 50Gi 볼륨에 비용이 발생할 수 있다. 승인 후 ArgoCD에서 `garm`만 수동으로 동기화한다. 두 시크릿이 준비됐는지 확인한다.

```bash
kubectl -n garm get externalsecret garm-config
kubectl -n garm get secret garm-config ghcr-pull-secret
kubectl -n garm get pvc garm-data
```

첫 관리자 등록 전에는 API를 `127.0.0.1:9997`에만 바인딩한다. Git에서 복제본 수를 1로 바꾸고 동기화한다. 루프백에만 바인딩하면 준비 상태 검사를 통과하지 않으므로 Pod에 직접 연결한다.

```bash
kubectl -n garm port-forward deployment/garm 9997:9997
```

별도 터미널에서 첫 설치에만 다음 명령을 실행한다. CLI 프로필은 접근을 제한한 관리 환경에 보관한다.

```bash
garm-cli init --name square-ci --url http://127.0.0.1:9997
garm-cli controller update --minimum-job-age-backoff 60
```

SSM의 `/infrastructure/garm/webhook.conf`에는 컨트롤러 ID가 포함된 루프백 웹훅 주소 하나를 지정하는 NGINX proxy_pass 지시문만 넣는다. 프록시 재시작 후 준비 상태와 인증서 만료일을 확인한다.

### 2. 풀 연결 전 점검

대상 비공개 저장소에만 GitHub App을 설치한다. 조직 러너 관리와 작업 이벤트 읽기 권한을 확인한다. 외부에는 `POST /webhooks/github`만 열고 두 저장소에서 workflow_job 이벤트만 구독한다. 서명이 틀린 요청은 거부해야 한다. CI 서브넷에서 메타데이터와 콜백에 연결할 내부 TLS 경로를 별도로 검증한다. 워커가 교체되면 Terraform에서 활성 노드의 송신 허용 목록을 갱신하고 풀의 내부 호스트 주소도 함께 갱신한다. Pod가 없는 노드는 연결을 받지 않는다.

조직 풀을 비활성 상태로 만들고 최소 0대, 최대 1대, AMD64, 시험 전용 라벨을 지정한다. E6 스팟, E5 스팟 순서로 설정한다. 운영 라벨은 시험과 비용 검토를 마친 뒤 적용한다.

## 검증

- 공급자에서 CI 구획 조회가 성공하고 다른 구획 조회가 거부되는지 확인한다.
- 작업이 없으면 VM이 0대인지 확인한다. 시험 작업이 끝나고 10분 뒤 VM, 부트 볼륨, 등록된 러너와 GARM 행을 대조한다.
- 재시작 후 컨트롤러 ID가 같아야 한다. 복구 전후에 풀과 자격 증명도 확인한다.

## 롤백

풀을 비활성화하고 Terraform의 이미지 허용 값을 제거해 신규 생성을 차단한다. 진행 중인 작업이 끝난 뒤 잔존 VM을 확인한다. 컨트롤러 이름과 풀, 생성 시도 태그가 일치하지 않으면 자동 삭제하지 않는다.

복제본을 0개로 줄이고 동기화한다. Pod가 종료되면 데이터 볼륨 전체와 같은 시점의 SSM 암호 버전을 함께 보존한다. 복원할 때는 원본 볼륨을 유지하고 복제한 데이터와 일치하는 암호로 한 개의 컨트롤러만 시작한다. PVC 보존 설정은 네임스페이스 삭제를 막지 못한다.
