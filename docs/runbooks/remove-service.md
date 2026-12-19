# 서비스 제거

미검증이다. 실제로 수행해 보지 않은 절차다.

## 목적과 범위

`projects/{service}/{env}/`로 배포한 서비스 환경 하나를 클러스터와 외부 자원에서 지운다. 서비스 저장소와 GHCR 이미지는 다루지 않는다.

## 사전 조건

- `KUBECONFIG=~/.kube/oke-squarek8s`로 클러스터에 접속할 수 있다.
- AWS SSM 파라미터를 지울 권한이 있다.
- 서비스 DB를 지우면 [PostgreSQL 설치 런북](postgresql-install.md)에서 만든 관리자 역할로 접속할 수 있어야 한다.

## 절차

### 1. 배포 정의 삭제

`projects/applicationset.yaml`은 `preserveResourcesOnDeletion: true`다. 그래서 Application이 지워져도 Rollout, Service, ExternalSecret, HTTPRoute는 클러스터에 남아 트래픽을 계속 받는다.

`projects/{service}/{env}/` 디렉터리를 지우는 PR을 머지한다. 서비스의 마지막 환경이면 `projects/{service}/` 디렉터리 전체를 지운다.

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

### 4. 외부 자원 정리

- SSM `/{env}/{service}/` 아래 파라미터를 지운다.
- 서비스 DB가 있으면 지운다.
- 외부 노출에 쓰던 Cloudflare 레코드를 지운다.

## 검증

```bash
kubectl -n {env} get rollout,service,externalsecret,httproute -l app.kubernetes.io/instance={service}
```

`No resources found`가 나와야 한다.

## 롤백

[배포 정의 삭제](#1-배포-정의-삭제) 단계의 PR을 revert한다. [남은 리소스 삭제](#3-남은-리소스-삭제) 단계 뒤에 revert해도 ArgoCD가 리소스를 다시 만든다. [외부 자원 정리](#4-외부-자원-정리) 단계에서 지운 SSM 값과 서비스 DB는 되돌릴 수 없다.

## 관련 문서

- [서비스 배포 규칙](../../projects/AGENTS.md)
- [서비스 DB 추가 런북](postgresql-service-db.md)
