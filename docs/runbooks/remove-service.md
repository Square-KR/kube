# 서비스 제거

미검증이다. 실제로 수행해 보지 않은 절차다.

## 목적과 범위

`projects/{service}/{env}/`로 배포한 서비스 환경 하나를 클러스터와 외부 자원에서 지운다. 서비스 저장소와 GHCR 이미지는 다루지 않는다.

## 사전 조건

- `KUBECONFIG=~/.kube/oke-squarek8s`로 클러스터에 접속할 수 있다.
- AWS SSM 파라미터를 지울 권한이 있다.
- 서비스 DB를 지우면 [PostgreSQL 설치 런북](postgresql-install.md)에서 만든 관리자 역할로 접속할 수 있어야 한다.

## 절차

### 공개 호스트 제거 준비

공개 호스트가 없으면 [배포 정의 삭제](#1-배포-정의-삭제)부터 수행한다.

1. [Bunny Application](../../networking/bunny/application.yaml)에서 서비스의 Pull Zone과 호스트를 확인한다. 기존 CNAME과 프록시 상태, TTL을 기록한다. 다른 서비스가 사용하는 원본 주소와 인증서는 유지한다.
2. 보존 중인 [CloudFront 배포별 `hosts`](../../charts/cloudfront/values.yaml)를 AWS 별칭과 대조한다. 두 목록이 다르면 [불일치](cloudfront.md#문제-해결)를 먼저 해소한다. 제거할 별칭이 배포의 마지막 별칭이면 여기서 중단한다. 빈 `hosts`로 배포하지 않는다. 배포와 구독, 함수, 웹 ACL, 인증과 IAM 권한의 처리 방침을 별도로 정한다.
3. [Bunny 검사](../../charts/bunny/tests/check.py)와 [매니페스트 검사](../../scripts/validate-manifests.sh), [CloudFront 정책 검사](../../scripts/test-cloudfront.py)의 입력을 확인한다. 대상 프로젝트나 호스트를 검사에 사용하면 같은 PR에서 검사 범위를 유지하도록 입력을 조정한다.

### 1. 배포 정의 삭제

`projects/applicationset.yaml`은 `preserveResourcesOnDeletion: true`다. 그래서 Application이 지워져도 Rollout, Service, ExternalSecret, HTTPRoute는 클러스터에 남아 트래픽을 계속 받는다.

`projects/{service}/{env}/` 디렉터리를 지우는 PR을 준비한다. 서비스의 마지막 환경이면 `projects/{service}/` 디렉터리 전체를 지운다. 공개 호스트가 없으면 [저장소 검사](../../AGENTS.md) 후 PR을 병합한다.

#### Bunny를 쓰는 서비스

1. 같은 PR에서 [Bunny Application](../../networking/bunny/application.yaml)의 `fileParameters`와 `zones`에서 해당 서비스만 제거한다. [Gateway](../../networking/gateway/gateway.yaml)의 9443 리스너와 `cert-manager.io/ignore-tls-listeners`에서 해당 리스너만 지운다. [원본 인증 정책](../../networking/gateway/bunny.yaml)과 `ExternalSecret`도 해당 서비스만 제거한다.
2. 보존 중인 [CloudFront Application](../../networking/cloudfront/application.yaml)의 `projects.{service}`와 배포의 `hosts`에서 해당 항목을 제거한다. [호스트 목록](../cloudfront-migration.md#배포와-호스트)과 [현재 구성](../../README.md#현재-구성)을 갱신한다. 공유 배포와 웹 ACL은 유지한다.
3. [저장소 검사](../../AGENTS.md)를 통과한 뒤 개별 CNAME이 없는 상태에서 해당 호스트와 일치할 와일드카드를 확인한다. 와일드카드가 일치하면 DNS 변경 전에 Cloudflare에서 그 호스트만 차단한다. 해당 호스트의 차단 응답과 다른 호스트의 정상 응답을 확인한다. 확인할 수 없으면 임시 차단을 되돌리고 중단한다.
4. 이 단계부터 대상 서비스의 공개 요청이 중단된다. 해당 호스트의 DNS 전용 CNAME만 지운다. 기존 TTL이 지난 뒤에도 외부 요청이 이어지면 [롤백](#롤백)한다.
5. AWS 배포에 대상 별칭이 있으면 해당 별칭만 제거하고 `Deployed`를 확인한다. PR을 병합한다. AWS 별칭과 Git의 `hosts`가 다르면 CronJob은 해당 배포의 함수와 캐시 변경을 중단한다. [CloudFront 보존 설정](cloudfront.md#검증)을 확인한다.

### 2. Application 삭제 확인

```bash
kubectl -n argocd get application {service}-{env}
```

`NotFound`가 나와야 한다.

### 3. 남은 리소스 삭제

이 단계는 `{env}`의 `{service}`를 멈춘다.

```bash
kubectl -n {env} delete rollout,service,externalsecret,httproute -l app.kubernetes.io/instance={service}
```

`projects/{service}/{env}/`에 chart 밖의 매니페스트가 있었으면 그 리소스도 직접 지운다.

Cloudflare에서 임시로 차단한 호스트는 443, 8443, 9443의 `HTTPRoute`가 모두 사라진 뒤 임시 차단만 해제한다. 해당 서비스가 다시 응답하면 차단을 복원한다. 원인을 확인할 때까지 외부 자원 정리를 중단한다.

### 4. 외부 자원 정리

- Bunny의 외부 리소스는 자동으로 삭제되지 않는다. 롤백이 필요 없을 때만 해당 서비스의 Crossplane 리소스를 정리한 뒤 Bunny에서 호스트와 전용 Pull Zone을 제거한다. `bunny` 네임스페이스에 남은 서비스 전용 `ExternalSecret`과 SSM `/infrastructure/bunny/origin/{service}/verify`를 정리한다. 공용 원본 주소와 공급자 인증 정보는 유지한다.
- SSM `/{env}/{service}/` 아래 파라미터를 지운다.
- 서비스 DB가 있으면 지운다.
- Cloudflare 프록시를 쓰던 서비스는 해당 호스트 전용 A 레코드만 지운다.

## 검증

```bash
kubectl -n {env} get rollout,service,externalsecret,httproute -l app.kubernetes.io/instance={service}
```

`No resources found`가 나와야 한다. 공개 호스트는 다음 항목을 따로 확인한다.

- Cloudflare의 개별 CNAME과 Bunny의 대상 호스트가 없는지 확인한다. 보존 중인 AWS 별칭과 배포의 `hosts`에도 해당 호스트가 없어야 한다.
- 와일드카드가 일치하면 DNS 조회에 주소가 나올 수 있다. 기존 서비스 경로로 외부에서 HTTPS 요청을 보내 제거한 앱이 응답하지 않는지 확인한다. 다른 서비스의 정상 응답도 확인한다.

## 롤백

[외부 자원 정리](#4-외부-자원-정리) 단계에서 지운 Pull Zone, SSM 값과 서비스 DB는 PR로 복원할 수 없다. 삭제 전에 복구 여부를 결정한다.

보존 중인 CloudFront 별칭을 제거한 경우 기록한 별칭을 AWS 배포에 복원하고 `Deployed`를 확인한다. [배포 정의 삭제](#1-배포-정의-삭제) PR을 병합한 경우 Git 변경을 되돌린다. ArgoCD의 리소스 복원과 [Bunny 경로](../../charts/bunny/README.md)를 검증한다. 기존 Bunny CNAME을 복원한다. 외부 HTTPS 요청이 서비스에 도달하는지 확인한다. DNS 캐시가 만료된 뒤 이번 작업에서 추가한 호스트 차단만 해제한다.

## 관련 문서

- [서비스 배포 규칙](../../projects/AGENTS.md)
- [서비스 DB 추가 런북](postgresql-service-db.md)
