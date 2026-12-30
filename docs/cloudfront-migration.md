# 공개 서비스의 CloudFront 전환 계획

## 목표와 범위

국내 사용자가 해외 엣지를 경유할 때 생기는 지연을 줄인다. 아래 네 호스트의 HTTP 요청은 CloudFront와 AWS WAF를 거쳐 OCI 서울의 Envoy로 보낸다. 웹과 API 주소, OKE, PostgreSQL, ArgoCD 배포 방식은 유지한다. Cloudflare는 권한 DNS, cert-manager의 DNS 인증, 운영 도구 프록시를 맡는다. Potato Diary의 R2 사진 저장소와 내부 서비스 통신은 이번 범위에서 제외한다.

[헬스체크 측정 기록](incidents/2026-12-30-cloudfront-probe.md)에서 API 첫 응답 시간 중앙값은 683.4ms에서 85.2ms로 줄었다. 이때 CloudFront가 기존 Cloudflare 프록시를 거쳐 원본에 접속했다. [운영 전환 기록](incidents/2026-12-30-cloudfront-cutover.md)에 OCI로 직접 연결한 결과와 통신사별 엣지를 정리했다.

## 배포와 전환 순서

운영 클러스터의 공개 `HTTPRoute` 6개 중 4개를 아래 순서로 옮긴다. 배포마다 별도 웹 ACL과 CloudFront 함수를 둔다. 배포 A는 `sqr.kr`과 API 두 개, 배포 B는 `mllm.kr`만 처리한다.

| 순서 | 배포 | 공개 호스트 | 점검 대상 |
|---|---|---|---|
| 1 | A | `sqr.kr` | `/api/health`, 가격표, 도메인 검색, Next.js 화면 이동과 정적 파일, 기존 API와 연동 |
| 2 | A | `domain-api.sqr.kr` | `/actuator/health`, 쿠키와 CORS 사전 요청, Google과 Kakao 로그인, DNS 가져오기, PortOne 서명과 중복 이벤트 처리 |
| 3 | A | `potato-api-prod.sqr.kr` | `/readyz`, 앱 로그인과 세션 갱신, Apple과 Google 인증, 사진 서명 URL 발급과 R2 업로드 |
| 4 | B | `mllm.kr` | `/api/health`, Better Auth 로그인, 학교 계정 연동, 피드백과 IP별 요청 제한 |

웹을 먼저 옮기면 API와 결제 경로를 그대로 둔 채 브라우저에서 전환 결과를 검증할 수 있다. 배포 A는 같은 원본에 호스트를 전달한다. 경로가 같은 서로 다른 서비스도 Envoy가 호스트로 구분한다. 정적 파일만 별도 캐시 동작을 사용한다.

[GARM 웹훅](../system/garm/webhook.yaml) `garm.sqr.kr`과 [ArgoCD](../networking/gateway/argocd-httproute.yaml) `argocd.sqr.kr`은 기존 Cloudflare 프록시와 Gateway를 계속 사용한다. 두 호스트는 새 리스너와 배포 별칭에서 제외한다.

`garm-ci.sqr.kr`은 [CI 서브넷 전용 경로](../system/garm/proxy.yaml)다. 공개 별칭에 추가하지 않는다. [기존 리다이렉트](../networking/gateway/http-redirect.yaml)는 호스트를 추가하지 않는다. CloudFront에서 웹의 HTTP 요청을 HTTPS로 돌리고 API와 웹훅도 HTTPS를 사용한다. 와일드카드 DNS는 변경하지 않는다.

## 원본과 접근 제어

OCI 서울의 [기존 LB](../networking/gateway/envoy.yaml)에 NSG 두 개를 연결한다. 80과 443은 기존 Cloudflare IPv4 대역만 허용한다. 8443은 [별도 NSG](../terraform/cloudfront.tf)로 CloudFront 원본 IPv4 대역만 허용한다. 두 경로가 LB 대역폭과 장애 영향을 공유한다. 리스너와 NSG를 바꿀 때 운영 도구도 확인한다.

[AWS IP 목록](https://ip-ranges.amazonaws.com/ip-ranges.json)의 `CLOUDFRONT_ORIGIN_FACING` 대역이 바뀌면 `python3 scripts/cloudfront-prefixes.py > /tmp/cloudfront-origin-ipv4.json`으로 새 목록을 생성한다. 성공한 결과를 `terraform/cloudfront-origin-ipv4.json`과 비교한다. 추가 대역을 먼저 적용한다. 새 경로를 검증한 뒤 폐기 대역을 제거한다. 각 단계에서 기존 Object Storage state로 Terraform plan과 apply를 수행한다.

원본은 DNS 전용 A 레코드 `origin-cf.sqr.kr`이다. [CloudFront 원본 설정](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/DownloadDistValuesOrigin.html)은 HTTPS 8443과 TLS 1.2를 사용한다. 원래 `Host`를 전달하므로 [Gateway](../networking/gateway/gateway.yaml)에서 기존 인증서를 공유한다. 새 리스너에는 `prod`의 라우트만 연결한다. 앱 chart의 `route.additionalSectionNames`가 복구용 기존 라우트와 별개로 새 라우트를 만든다.

다른 AWS 고객도 같은 대역을 쓴다. CloudFront가 배포마다 다른 [원본 전용 헤더](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/add-origin-custom-headers.html) `X-Origin-Verify`를 넣는다. [Envoy 인증 정책](../networking/gateway/cloudfront.yaml)이 이를 검증하고 앱 전달 전에 제거한다. 키는 서울 리전 SSM SecureString에서 읽는다. 키를 교체할 때는 두 값을 먼저 허용한다. 배포의 헤더 변경이 전파된 뒤 이전 키를 제거한다. CloudFront 설정 조회 권한도 제한한다.

## 애플리케이션 호환성

세 앱이 `CF-Connecting-IP`를 신뢰한다. 이전 기간에는 [CloudFront 함수의 viewer.ip](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/functions-event-structure.html)로 이 헤더를 항상 덮어쓴다. 값은 포트가 없는 IP 하나만 전달한다. 클라이언트가 보낸 동명 헤더와 중복 값은 버린다. 배포의 기본 도메인과 미등록 호스트도 함수에서 거부한다.

| 저장소 | 확인한 위치 | 검증 대상 |
|---|---|---|
| `domain-backend` | `ClientIpResolver.kt` | 로그인, 인증번호, 비밀번호 초기화, 도메인 조회 제한과 IPv6 앞 64비트 집계 |
| `honami` | `src/lib/client-ip.ts`, `src/features/auth/auth.ts` | 인증과 피드백에서 같은 IP 판정 |
| `potato-diary` | `apps/server/src/auth.ts` | Better Auth가 사용자별 IP를 구분하는지 확인 |

기본 경로는 `CachingDisabled`와 [AllViewer](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-managed-origin-request-policies.html)를 쓴다. 쿠키와 인증 헤더, 쿼리를 전달한다. 지원하는 오류 응답의 최소 캐시 시간도 0초다. 로그인, 결제, 업로드는 헬스체크로 검증할 수 없다. 실제 결제를 재전송하지 않고 테스트 계정과 샌드박스를 사용한다. 앱의 개인정보 처리방침에 적힌 Cloudflare 중계 설명도 실제 처리 경로와 대조한다.

## 용량과 비용

2026-11-30 00시부터 2026-12-30 00시 직전까지 한국 시간 기준 [OCI LB 지표](https://docs.oracle.com/en-us/iaas/Content/Balance/Reference/loadbalancermetrics.htm)에서 `lbComponent=Loadbalancer`인 두 시계열의 `BytesSent`를 720시간 합산한 값은 16.67GB다. 기존 캐시와 TLS 처리 때문에 CloudFront 청구량과 차이가 난다. 두 리스너가 TCP라 `HttpRequests`가 0으로 집계됐다.

[Free 정액제](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/flat-rate-pricing-plan.html)는 배포당 월 100만 요청, 100GB와 WAF 규칙 5개를 포함한다. 배포 A의 서비스 세 곳은 한도를 공유한다. 과도한 사용이 지속되면 성능이 제한될 수 있다. 기존 LB를 공유하므로 추가 LB 기본료는 없다. OCI 전송 비용과 구독 전후의 종량제 사용분은 별도다.

두 웹 ACL은 IP당 5분에 3,000건을 기준으로 요청을 제한한다. AWS 관리형 IP 평판 목록과 알려진 악성 입력 규칙은 차단하고 일반 규칙은 집계한다. 해외 결제 알림과 로그인을 위해 국가 제한은 두지 않는다.

## 전환과 복구

1. 각 배포에 미국 동부 버지니아 북부 리전의 ACM 인증서와 별도 웹 ACL을 연결한다. 인증서 검증 레코드는 DNS 전용으로 유지한다. 정액제가 `FREE`, `ACTIVE`인 배포만 활성화한다.
2. NSG 연결 전에 두 Envoy에서 키 누락과 배포 간 키 혼용을 거부하는지 확인한다. NSG 연결 후 `curl --connect-to`로 각 공개 호스트의 SNI와 주소를 유지한 채 배포에 접속한다. TLS, 헬스체크, 화면, API, 세션과 CORS 응답을 기존 경로와 비교한다.
3. 표 순서로 프록시 A 레코드를 해당 배포의 DNS 전용 CNAME으로 교체한다. 루트 도메인은 [CNAME 평탄화](https://developers.cloudflare.com/dns/manage-dns-records/how-to/create-zone-apex/)를 쓴다. 기존 MX와 TXT는 유지한다. 각 호스트의 DNS와 HTTPS 응답을 확인한 뒤 다음 호스트로 넘어간다.
4. 인증 우회, 세션 혼입이나 정상 웹훅 검증 실패가 발생하면 중단한다. 외부 검사에서 3회 연속 실패해도 이전 경로로 복구한다. 해당 호스트만 기존 LB 공인 IP를 가리키는 Cloudflare 프록시 A 레코드로 되돌린다. DNS 캐시가 만료될 때까지 두 경로를 유지한다. 다른 서비스가 공유하는 배포를 삭제하지 않는다.

## 프로젝트별 설정

[정책 적용 기록](incidents/2026-12-30-cloudfront-policy.md)에 운영 검증 결과가 있다.

각 프로젝트의 `projects/<서비스>/prod/values.yaml`에서 `cloudfront`를 선언한다. [중앙 Application](../networking/cloudfront/application.yaml)이 파일을 각각 읽고 [Helm chart](../charts/cloudfront/)가 배포 단위로 묶는다. 서비스별 Application은 공유 리소스를 수정하지 않는다.

| 설정 | 범위와 동작 |
|---|---|
| `cache.enabled` | 웹에서만 켤 수 있다. 끄면 다음 조정에서 배포의 정적 파일 캐시 동작을 제거한다. 브라우저 캐시는 별개다 |
| `cache.paths` | 공개 빌드 파일인 `/_next/static/*`만 허용한다. HTML, 이미지 최적화, 로그인, API는 기본 동작에 남긴다 |
| `security.profile` | `web`은 정적 파일을 허용한다. `api`는 같은 배포에서 웹의 정적 파일 경로로 접근하면 404를 반환한다 |
| `security.blockedUserAgents` | 해당 호스트에서 대소문자 구분 없이 지정한 문자열을 포함하는 요청을 403으로 거부한다. 빈 배열이면 허용한다. 이 검사는 실제 크롤러의 신원을 증명하지 않는다 |
| `security.wafProfile` | [공유 프로필](../charts/cloudfront/values.yaml)에서 하나를 고른다. 같은 배포의 호스트끼리 다르면 Helm 렌더링을 중단한다 |

`wafProfiles`에서 `requestsPerFiveMinutes`는 한 배포에 들어오는 동일 IP의 요청을 합산한다. 관리형 그룹의 `enforce`는 AWS의 개별 규칙 동작을 따르고 `count`는 그룹의 차단 결과를 집계로 바꾼다. 기본 `standard`는 일반 규칙 그룹을 집계만 한다. `strict`는 해당 그룹의 개별 차단 동작도 적용하므로 본문 크기 제한과 오탐을 점검한 뒤 선택한다. 지표와 샘플링은 꺼져 있다. [Free 요금제](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/flat-rate-pricing-plan.html)는 헤더에 따른 WAF 분기를 지원하지 않는다.

정적 파일은 [UseOriginCacheControlHeaders-QueryStrings](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-managed-cache-policies.html)를 쓴다. 최소 TTL과 기본 TTL은 0초다. 원본의 캐시 지시를 최대 1년까지 반영한다. 호스트와 쿼리를 캐시 키로 구분하고 정적 요청에서만 쿠키와 인증 헤더를 제거한다. 공유 배포에 앱을 추가할 때는 경로가 다른 서비스의 응답을 캐싱하지 않는지 먼저 검증한다.

## 관리 경계

[ACK](../networking/ack-wafv2/application.yaml)가 기존 웹 ACL을 인수한다. 삭제 정책은 `retain`이고 IAM은 생성과 삭제를 허용하지 않는다. CloudFront 배포의 원본 헤더는 ACK의 일반 문자열 필드에 노출될 수 있다. 대신 [조정 작업](../charts/cloudfront/reconcile.py)이 AWS 설정을 메모리에서 읽어 함수와 정적 파일 동작만 갱신한다. 원본 키를 Git과 ConfigMap에 쓰지 않는다. DNS, 인증서, 배포 생성과 Free 구독은 이 작업의 범위 밖이다.

컨트롤러 두 개는 전용 IAM 사용자와 서울 리전 SSM의 `/infrastructure/cloudfront/controllers/` 아래 SecureString을 각각 사용한다. [권한 준비 스크립트](../scripts/cloudfront-access.py)는 OKE NAT의 공인 IPv4 한 개에서만 지정한 AWS 자원을 읽거나 수정하도록 제한한다. NAT를 교체하면 새 주소로 `uv run --no-project --with boto3 --with pyyaml scripts/cloudfront-access.py --nat <새주소> --write`의 권한 범위를 확인하고 `--apply`를 추가한다. `--write` 없이 적용하면 읽기 전용으로 돌아간다. 키를 회전할 때는 새 키를 SSM에 넣고 ExternalSecret 갱신과 ACK 재시작 후 기존 키를 폐기한다.

ArgoCD 동기화 후 `kubectl -n cloudfront get webacls.wafv2.services.k8s.aws,externalsecrets,jobs`로 조정 결과를 확인한다. 함수 변경은 개발 단계 테스트 후 게시한다. 캐시 동작은 함수가 전파된 다음 실행에서 적용한다. ArgoCD 동기화만으로 AWS 반영 여부를 판단하지 않는다. 정책 복구는 변경한 프로젝트 설정이나 프로필을 Git에서 되돌린다. CronJob을 삭제해도 마지막 AWS 설정은 남는다.
