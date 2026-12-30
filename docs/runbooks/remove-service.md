# 서비스 제거

미검증이다. 실제로 수행해 보지 않은 절차다.

## 목적과 범위

`projects/{service}/{env}/`로 배포한 서비스 환경 하나를 클러스터와 외부 자원에서 지운다. 서비스 저장소와 GHCR 이미지는 다루지 않는다.

## 사전 조건

- `KUBECONFIG=~/.kube/oke-squarek8s`로 클러스터에 접속할 수 있다.
- AWS SSM 파라미터를 지울 권한이 있다.
- 서비스 DB를 지우면 [PostgreSQL 설치 런북](postgresql-install.md)에서 만든 관리자 역할로 접속할 수 있어야 한다.

## 절차

### CloudFront 공개 호스트 제거 준비

CloudFront를 쓰지 않으면 [배포 정의 삭제](#1-배포-정의-삭제)부터 수행한다.

1. [배포별 `hosts`](../../charts/cloudfront/values.yaml)를 AWS 배포의 전체 별칭과 대조한다. 두 목록이 다르면 [불일치](cloudfront.md#문제-해결)를 먼저 해소한다. 기존 별칭과 DNS 레코드, 프록시 상태, TTL을 기록한다.
2. 제거 후 배포에 호스트가 하나도 남지 않으면 여기서 중단한다. 빈 `hosts`로 배포하지 않는다. 마지막 호스트는 배포와 구독, 함수, 웹 ACL, 원본 인증과 IAM 권한의 처리 방침을 별도로 정한다.
3. [매니페스트 검사](../../scripts/validate-manifests.sh)는 `domain-frontend`와 `domain-backend`의 운영 설정으로 공유 웹 ACL 충돌을 검사한다. [정책 검사](../../scripts/test-cloudfront.py)는 `sqr.kr`과 `domain-api.sqr.kr`에 의존한다. 이 서비스나 호스트를 제거하면 같은 PR에서 기존 검사가 계속 같은 동작을 검증하도록 입력을 조정한다.

### 1. 배포 정의 삭제

`projects/applicationset.yaml`은 `preserveResourcesOnDeletion: true`다. 그래서 Application이 지워져도 Rollout, Service, ExternalSecret, HTTPRoute는 클러스터에 남아 트래픽을 계속 받는다.

`projects/{service}/{env}/` 디렉터리를 지우는 PR을 준비한다. 서비스의 마지막 환경이면 `projects/{service}/` 디렉터리 전체를 지운다. CloudFront를 쓰지 않으면 [저장소 검사](../../AGENTS.md) 후 PR을 병합한다.

#### CloudFront를 쓰는 서비스

1. 같은 PR에서 [중앙 Application](../../networking/cloudfront/application.yaml)의 `projects.{service}` 항목과 배포의 `hosts`에서 해당 서비스의 호스트만 제거한다. [호스트 목록](../cloudfront-migration.md#배포와-호스트)과 [현재 구성](../../README.md#현재-구성)을 갱신한다. 남은 호스트가 쓰는 배포, 함수, 웹 ACL, 리스너, 원본 인증 키를 유지한다.
2. [저장소 검사](../../AGENTS.md)를 통과한 뒤 제거할 호스트의 DNS 전용 CNAME만 지운다. 다른 호스트의 레코드, MX, TXT와 원본 A 레코드는 유지한다. Cloudflare에서 대상 CNAME의 삭제를 확인한다. 기존 TTL만큼 기다린 뒤 공개 HTTPS 경로로 앱에 도달하지 않는지 확인한다. 앱이 응답하면 [롤백](#롤백)한다.
3. DNS와 HTTPS 확인을 마친 뒤 AWS 배포에서 해당 별칭만 제거한다. `Deployed`를 확인한 뒤 PR을 병합한다. AWS 별칭과 Git의 `hosts`가 다르면 CronJob은 해당 배포의 함수와 캐시 변경을 중단한다. [CloudFront 검증](cloudfront.md#검증)으로 남은 호스트의 동작을 확인한 뒤 다음 단계로 넘어간다.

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

CloudFront를 쓰던 호스트의 443 복구 경로와 8443 원본 경로에 대상 서비스의 `HTTPRoute`가 남아 있는지 확인한다. 해당 라우트가 남아 있으면 외부 자원 정리를 중단한다.

### 4. 외부 자원 정리

- SSM `/{env}/{service}/` 아래 파라미터를 지운다.
- 서비스 DB가 있으면 지운다.
- Cloudflare 프록시를 쓰던 서비스는 해당 호스트 전용 A 레코드만 지운다.

## 검증

```bash
kubectl -n {env} get rollout,service,externalsecret,httproute -l app.kubernetes.io/instance={service}
```

`No resources found`가 나와야 한다. 공개 호스트를 제거했으면 다음 항목을 확인한다.

- Cloudflare에서 대상 레코드의 삭제를 확인한다. 권한 DNS에서 A와 AAAA를 조회해 기존 서비스 주소가 남아 있는지 확인한다. 루트 도메인의 CNAME 평탄화를 감안한다.
- 기존 서비스 경로로 외부에서 HTTPS 요청을 보내 제거한 앱이 응답하지 않는지 확인한다.
- CloudFront를 쓰던 호스트는 AWS 별칭과 배포의 `hosts`에서도 사라져야 한다. 같은 배포에 남은 호스트는 정상 응답해야 한다.

## 롤백

[외부 자원 정리](#4-외부-자원-정리) 단계에서 지운 SSM 값과 서비스 DB는 PR로 복원할 수 없다. 삭제 전에 복구 여부를 결정한다.

CloudFront 별칭을 제거한 경우 기록한 별칭을 AWS 배포에 복원한다. `Deployed`를 확인한다. [배포 정의 삭제](#1-배포-정의-삭제) PR을 병합한 경우 Git에서 변경을 되돌린다. ArgoCD의 리소스 복원을 확인한다.

CloudFront를 쓰면 [공개 호스트 등록](cloudfront.md#공개-호스트-등록)과 같이 호스트 이름을 유지한 채 배포 주소로 직접 연결해 HTTPS 응답을 확인한다. DNS를 변경한 서비스는 기록한 설정을 복원한다. 공개 호스트의 DNS와 외부 HTTPS 응답을 확인한다. 비공개 서비스는 기존 접속 경로에서 응답을 확인한다. CloudFront를 쓰면 [CloudFront 검증](cloudfront.md#검증)을 반복한다.

## 관련 문서

- [서비스 배포 규칙](../../projects/AGENTS.md)
- [서비스 DB 추가 런북](postgresql-service-db.md)
