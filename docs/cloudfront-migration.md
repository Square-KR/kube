# 공개 서비스의 CloudFront 구성

공개 웹과 API는 CloudFront와 AWS WAF를 거쳐 OCI 서울의 Envoy에 연결한다. Cloudflare는 권한 DNS와 인증서 발급을 위한 DNS 검증, 운영 도구 프록시를 맡는다. 설정을 변경하거나 장애에서 복구할 때는 [CloudFront 운영 런북](runbooks/cloudfront.md)을 따른다.

## 배포와 호스트

| 배포 | 프로젝트 | 호스트 | 정적 파일 캐시 |
|---|---|---|---|
| A | [domain-frontend](../projects/domain-frontend/prod/values.yaml) | `sqr.kr` | 사용 |
| A | [domain-backend](../projects/domain-backend/prod/values.yaml) | `domain-api.sqr.kr` | 사용 안 함 |
| A | [potato-diary](../projects/potato-diary/prod/values.yaml) | `potato-api-prod.sqr.kr` | 사용 안 함 |
| B | [honami](../projects/honami/prod/values.yaml) | `mllm.kr` | 사용 |

각 배포는 웹 ACL과 CloudFront 함수를 하나씩 사용한다. 배포 A의 세 호스트는 IP별 요청 제한과 [Free 정액제](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/flat-rate-pricing-plan.html) 사용량을 공유한다. 배포 B의 사용량과 제한은 독립적이다.

[ArgoCD](../networking/gateway/argocd-httproute.yaml)와 [GARM 웹훅](../system/garm/webhook.yaml)은 Cloudflare 프록시를 사용한다. [GARM의 내부 프록시](../system/garm/proxy.yaml)는 CI 서브넷에서만 접근할 수 있다. 세 호스트 모두 CloudFront 배포 별칭에서 제외한다.

## 프로젝트별 설정

[중앙 Application](../networking/cloudfront/application.yaml)이 각 프로젝트의 `prod/values.yaml`을 읽는다. [CloudFront chart](../charts/cloudfront/)는 `route.hostnames`로 호스트를 식별하고 `cloudfront` 설정을 배포 단위로 묶는다. 공유 자원은 중앙 Application만 관리한다.

| `cloudfront` 하위 필드 | 적용 범위 | 동작 |
|---|---|---|
| `cache.enabled` | 웹 | 정적 파일 캐시를 켜거나 끈다. 브라우저 캐시는 별개다 |
| `cache.paths` | 웹 | 캐시를 켜면 `/_next/static/*` 한 경로만 허용한다 |
| `security.profile` | 호스트 | `web`은 정적 파일을 허용한다. `api`는 같은 경로에 404를 반환한다 |
| `security.blockedUserAgents` | 호스트 | User-Agent에 목록의 문자열이 포함되면 대소문자 구분 없이 403을 반환한다. 빈 배열이면 이 검사를 건너뛴다 |
| `security.wafProfile` | 배포 | [공유 프로필](../charts/cloudfront/values.yaml)을 선택한다. 같은 배포의 호스트끼리 다르면 Helm 렌더링을 중단한다 |

### 캐시와 사용자 IP

CloudFront는 [경로에 따라 캐시 동작을 선택한다](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/DownloadDistValuesCacheBehavior.html). 같은 배포의 API에도 웹의 정적 파일 경로가 적용되므로 [요청 함수](../charts/cloudfront/viewer.js)가 API 호스트에서 해당 경로를 차단한다.

- 정적 파일은 [UseOriginCacheControlHeaders-QueryStrings](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-managed-cache-policies.html)를 쓴다. 호스트와 쿼리를 캐시 키에 포함하고 쿠키와 인증 헤더를 제거한다. 최소 TTL과 기본 TTL은 0초다. 원본의 캐시 지시를 최대 1년까지 반영한다.
- HTML, 이미지 최적화, 로그인과 API는 기본 동작인 `CachingDisabled`와 [AllViewer](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-managed-origin-request-policies.html)를 사용한다. 원본에 쿠키, 인증 헤더와 쿼리를 전달한다. 오류 응답의 최소 캐시 시간도 0초다.

`domain-backend`, `honami`, `potato-diary`는 기존 `CF-Connecting-IP` 헤더를 읽는다. 요청 함수가 클라이언트가 보낸 값을 [CloudFront가 관측한 접속 IP](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/functions-event-structure.html) 하나로 덮어쓴다. 앞에 다른 프록시가 있으면 그 프록시의 주소가 들어간다.

### WAF와 봇 정책

두 배포 모두 `standard`를 사용한다. `requestsPerFiveMinutes`는 한 배포에서 같은 IP로 들어오는 요청을 합산한다. 기본 기준은 5분에 3,000건이다. 국가 제한, 지표와 요청 샘플링은 꺼져 있다.

| AWS 관리형 그룹 | `standard` | `strict` |
|---|---|---|
| IP 평판 목록 | AWS 개별 규칙 동작 | AWS 개별 규칙 동작 |
| 알려진 악성 입력 | AWS 개별 규칙 동작 | AWS 개별 규칙 동작 |
| 일반 웹 공격 | 집계만 수행 | AWS 개별 규칙 동작 |

`enforce`는 각 규칙의 기본 동작을 따른다. IP 평판 목록에서 DDoS 의심 IP는 집계만 한다. `count`는 그룹의 차단 결과를 집계로 바꾼다. Free에서는 요청 헤더로 WAF 정책을 나눌 수 없다. 호스트별 User-Agent 차단은 요청 함수가 담당하며 크롤러의 신원은 검증하지 않는다.

## 원본과 접근 제어

[OCI LB](../networking/gateway/envoy.yaml) 한 대에 NSG 두 개를 연결한다. 두 경로가 대역폭과 장애 영향을 공유한다.

| 포트 | 허용한 출발지 | 용도 |
|---|---|---|
| 80과 443 | Cloudflare IPv4 | 운영 도구와 공개 앱의 복구용 라우트 |
| 8443 | [CloudFront 원본 IPv4](../terraform/cloudfront.tf) | `prod` 네임스페이스의 공개 앱 |

공개 호스트는 배포를 가리키는 DNS 전용 CNAME을 사용한다. 루트 도메인은 [CNAME 평탄화](https://developers.cloudflare.com/dns/manage-dns-records/how-to/create-zone-apex/)를 사용한다. 원본용 DNS 전용 A 레코드 `origin-cf.sqr.kr`은 LB를 가리킨다. CloudFront가 HTTPS로 원래 `Host`를 전달하면 [Gateway](../networking/gateway/gateway.yaml)가 인증서와 라우트를 선택한다.

다른 AWS 고객도 같은 원본 IP 대역을 쓴다. CloudFront는 배포별로 다른 [원본 전용 헤더](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/add-origin-custom-headers.html) `X-Origin-Verify`를 넣는다. [Envoy 인증 정책](../networking/gateway/cloudfront.yaml)이 SSM에서 가져온 키와 대조한 뒤 앱에 전달하기 전에 헤더를 제거한다.

## 관리 경계

| 관리 주체 | 관리 대상 |
|---|---|
| [ACK WAFv2](../networking/ack-wafv2/application.yaml) | 기존 웹 ACL의 규칙. 삭제 정책은 `retain`이며 IAM은 생성과 삭제를 허용하지 않는다 |
| [CloudFront CronJob](../charts/cloudfront/reconcile.py) | 기존 배포의 요청 함수와 정적 파일 캐시 동작 |
| Terraform | OCI 네트워크와 NSG |
| GitOps 밖에서 관리 | DNS, 인증서, 배포 생성, Free 구독, [컨트롤러 IAM 권한](runbooks/cloudfront.md#관리-권한과-원본-대역) |

ACK의 배포 리소스에는 원본 키가 일반 문자열로 노출될 수 있다. CronJob은 AWS 설정을 메모리에서 읽고 원본 키를 Git이나 ConfigMap에 기록하지 않는다. 배포 설정 조회 권한으로 키를 읽을 수 있으므로 접근을 제한한다.

## 관련 기록

- [서울 엣지 사전 측정](incidents/2026-12-30-cloudfront-probe.md)
- [호스트별 DNS 전환과 통신사별 측정](incidents/2026-12-30-cloudfront-cutover.md)
- [캐시와 WAF 정책 적용 검증](incidents/2026-12-30-cloudfront-policy.md)
