# CloudFront 정책 변경과 복구

마지막 검증일은 2026-12-30이다. 검증 범위는 [운영 배포 두 개의 캐시와 WAF 설정](../incidents/2026-12-30-cloudfront-policy.md)이다. 공개 호스트 등록과 제거, 장애 시 DNS 복구, NAT 교체와 키 교체는 미검증이다.

## 목적과 범위

기존 배포에 공개 호스트를 등록하거나 [프로젝트별 설정](../cloudfront-migration.md#프로젝트별-설정)을 변경한다. 서비스를 제거할 때는 [서비스 제거 런북](remove-service.md)을 따른다. 배포와 구독은 유지한다.

## 사전 조건

- [현재 구성](../../README.md#현재-구성)과 [배포별 호스트 목록](../cloudfront-migration.md#배포와-호스트)에서 변경 범위를 확인한다.
- 저장소 루트에서 작업한다. 클러스터 조회에는 `KUBECONFIG=~/.kube/oke-squarek8s`를 사용한다.

## 절차

### 공개 호스트 등록

기존 배포에 추가하는 절차다. [CronJob](../../charts/cloudfront/reconcile.py)은 AWS 배포의 별칭 집합과 Git의 `hosts`가 다르면 해당 배포의 함수와 캐시 변경을 `unexpected aliases`로 중단한다. 별칭과 DNS는 직접 관리한다.

1. AWS 별칭과 [배포별 `hosts`](../../charts/cloudfront/values.yaml)가 같은지 확인한다. 기존 별칭과 DNS 레코드 유무, 프록시 상태, TTL을 기록한다. 배포의 ACM 인증서와 [Gateway](../../networking/gateway/gateway.yaml) 인증서가 새 호스트를 포함하는지 확인한다.
2. `projects/<서비스>/prod/values.yaml`에 `route.hostnames`와 [정책](#정책-변경)을 적는다. `route.sectionName`은 복구용 443 리스너로 지정한다. `route.additionalSectionNames`에 같은 호스트의 8443 리스너를 넣는다. 새 8443 리스너는 [원본 인증 정책](../../networking/gateway/cloudfront.yaml)에서 해당 배포의 키로 보호한다.
   - Bunny를 함께 운영하는 동안에는 호스트별로 9443 리스너도 추가한다. 443 인증서를 재사용하고 `cert-manager.io/ignore-tls-listeners`와 `route.additionalSectionNames`에 리스너 이름을 넣는다.
   - SSM의 `/infrastructure/bunny/origin/<서비스>/verify`에 서비스별 키를 `SecureString`으로 등록한다. [Bunny 인증 정책](../../networking/gateway/bunny.yaml)에서 해당 리스너의 `X-Origin-Verify`를 검증하고 앱에 전달하기 전에 제거한다.
3. [중앙 Application](../../networking/cloudfront/application.yaml)의 `fileParameters`에 서비스마다 `name`을 `projects.<서비스>`로, `path`를 `../../projects/<서비스>/prod/values.yaml`로 한 번만 등록한다. 같은 PR에서 배포의 `hosts`와 [호스트 목록](../cloudfront-migration.md#배포와-호스트), [현재 구성](../../README.md#현재-구성)을 갱신한다.
4. [검사](#검사와-동기화)를 통과한 뒤 AWS 배포에 별칭을 추가한다. `Deployed`를 확인한 뒤 PR을 병합한다. ArgoCD에서 서비스와 `gateway`의 동기화를 확인한다. [검증](#검증)을 마칠 때까지 DNS를 유지한다.
5. [전환 기록](../incidents/2026-12-30-cloudfront-cutover.md#검증)처럼 호스트 이름을 유지한 채 배포 주소로 직접 연결한다. 새 호스트와 기존 호스트의 HTTPS 응답과 443 복구 경로를 확인한다. 새 호스트만 해당 배포를 가리키는 DNS 전용 CNAME으로 전환한다. MX, TXT와 원본 A 레코드는 유지한다. 권한 DNS 응답과 외부 HTTPS 응답을 다시 확인한다.

### 정책 변경

`projects/<서비스>/prod/values.yaml`의 `cloudfront`를 수정한다. 웹의 정적 파일 캐시를 켜는 예시다.

```yaml
cloudfront:
  cache:
    enabled: true
    paths:
      - /_next/static/*
  security:
    profile: web
    wafProfile: standard
    blockedUserAgents: []
```

- 캐시를 끄려면 `cache.enabled`를 `false`로 설정한다. 배포 이름과 같은 루트 도메인의 웹만 캐시를 켠다. API는 `security.profile`을 `api`로 두고 캐시를 끈다.
- 특정 호스트에서만 User-Agent를 차단하려면 `blockedUserAgents`에 문자열을 추가한다. 각 항목에는 영문자, 숫자와 `._/-`만 사용하고 길이는 3자에서 64자로 제한한다.
- 웹 ACL을 바꾸려면 같은 배포에 속한 모든 프로젝트의 `wafProfile`을 함께 수정한다. `strict`를 적용하기 전에 오탐과 본문 크기 제한을 점검한다. [공유 프로필](../../charts/cloudfront/values.yaml)을 직접 고치면 해당 프로필을 사용하는 모든 배포에 영향을 준다.

### 검사와 동기화

`scripts/validate-manifests.sh`로 렌더링과 정책을 검사한다. `scripts/check-invariants.sh`로 라우트와 원본 인증, 중앙 등록을 대조한다. [저장소 검사](../../AGENTS.md)를 통과한 뒤 호스트를 등록할 때는 [AWS 별칭 추가](#공개-호스트-등록)를 먼저 마친다. PR을 병합한다. ArgoCD에서 `cloudfront`와 `ack-wafv2`가 모두 `Synced`, `Healthy`인지 확인한다.

## 검증

```bash
kubectl -n argocd get applications cloudfront ack-wafv2
kubectl -n cloudfront get webacls.wafv2.services.k8s.aws,externalsecrets,jobs
kubectl -n cloudfront get jobs --sort-by=.metadata.creationTimestamp
```

AWS 별칭과 Git의 `hosts`가 배포별로 같은지 확인한다. 웹 ACL 두 개의 `Ready`와 `ACK.ResourceSynced`가 참인지 확인한다. ExternalSecret 두 개의 `Ready`도 확인한다. 최신 Job의 이름으로 `kubectl -n cloudfront logs job/<이름>`을 실행한다.

함수와 캐시를 동시에 바꾸면 CronJob이 함수 테스트와 게시를 먼저 수행한다. 다음 실행에서 배포 상태가 `Deployed`이면 캐시 동작을 적용한다. 최종 로그에서 두 배포 모두 `function change False cache change False`인지 확인한다.

- 캐시를 켠 웹의 실제 `/_next/static/` 파일을 같은 엣지에서 두 번 요청한다. 두 번째 응답의 `X-Cache`가 `Hit from cloudfront`인지 확인한다. 같은 경로를 API 호스트로 요청하면 404여야 한다.
- HTML, API와 세션 조회를 반복한다. 응답이 캐시에 적중하지 않는지 확인한다. 로그인과 업로드는 테스트 계정으로, 결제 알림은 샌드박스로 검증한다.

## 롤백

정책 변경을 Git에서 되돌린 뒤 검증 절차를 반복한다. CronJob을 삭제해도 이전 AWS 설정으로 돌아가지 않는다.

등록을 취소하면 변경 전 DNS 설정을 복원한다. 기존 레코드가 없으면 [와일드카드 프록시와 443 복구 라우트](remove-service.md#cloudfront를-쓰는-서비스)를 먼저 확인한다. 와일드카드가 일치하면 해당 호스트만 차단한다. 새 CNAME만 지운다. DNS 캐시가 만료된 뒤 추가한 별칭만 제거한다. 등록 PR을 병합한 경우 Git 변경도 되돌린다. 임시 차단은 [해당 라우트 제거](remove-service.md#3-남은-리소스-삭제)를 확인한 뒤 해제한다. 기존 호스트에서 [검증](#검증)을 반복한다.

DNS 복구는 미검증이다. 인증 우회, 세션 혼입, 정상 웹훅 서명 검증 실패가 발생하거나 외부 검사가 3회 연속 실패하면 해당 호스트의 기존 443 라우트부터 확인한다. 해당 호스트만 LB 공인 IP를 가리키는 Cloudflare 프록시 A 레코드로 되돌린다. MX와 TXT는 유지한다. DNS 캐시가 만료될 때까지 두 경로를 유지한다. 다른 호스트가 공유하는 배포는 삭제하지 않는다.

## 문제 해결

- `unexpected aliases` 오류가 나면 AWS 배포의 전체 별칭을 같은 배포의 `hosts`와 대조한다. 진행 중인 등록이나 제거가 없으면 불일치 원인을 확인한 뒤 둘을 맞춘다.
- `shared ACL profiles must match` 오류가 나면 배포를 공유하는 프로젝트의 `wafProfile`을 비교한다.
- `unpublished function changes` 오류가 나면 AWS에 게시하지 않은 함수 초안과 Git의 정책을 비교한다. 초안의 처리 방법을 결정한 뒤 다시 동기화한다.
- `AccessDenied` 오류가 나면 OKE NAT의 출발지 주소와 IAM 정책을 확인한다.

### 관리 권한과 원본 대역

- NAT 교체는 미검증이다. 공인 IP가 바뀌면 `uv run --no-project --with boto3 --with pyyaml scripts/cloudfront-access.py --nat <새주소> --write`로 [권한 범위](../../scripts/cloudfront-access.py)를 확인한다. 반영할 때는 `--apply`를 추가한다. `--write`를 빼고 적용하면 두 IAM 사용자의 권한이 읽기 전용으로 바뀐다.
- IAM 키 교체는 미검증이다. 서울 리전 SSM의 `/infrastructure/cloudfront/controllers/` 아래 해당 SecureString을 새 키로 갱신한다. ExternalSecret 갱신과 ACK 재시작 후 동기화를 확인하고 이전 키를 폐기한다.
- 원본 인증 키 교체는 미검증이다. 먼저 해당 배포의 ExternalSecret이 주기적으로 갱신되는지 확인한다. 해당 배포의 SSM 경로에 새 키를 `origin-key-next`로 저장한다. ExternalSecret의 `primary`는 유지한다. 같은 배포의 `origin-key-next`를 `next`로 추가한다. Envoy가 두 키를 허용하는지 확인한다. CloudFront의 원본 헤더를 교체한다. 배포 전파를 확인한 뒤 `origin-key`를 새 키로 갱신한다. `primary` 갱신을 확인한 뒤 `next`와 임시 SSM 파라미터를 제거한다.
- [AWS 원본 대역](https://ip-ranges.amazonaws.com/ip-ranges.json)이 바뀌면 `python3 scripts/cloudfront-prefixes.py`의 결과와 `terraform/cloudfront-origin-ipv4.json`을 비교한다. 추가 대역을 먼저 반영한다. 새 경로를 검증한 뒤 폐기 대역을 제거한다. 각 단계에서 기존 Object Storage state로 Terraform plan을 확인한 뒤 apply한다.

## 관련 문서

- [CloudFront 구성](../cloudfront-migration.md)
- [새 클러스터 구축](new-cluster.md)
