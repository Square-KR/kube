# Bunny CDN 서비스 전환

신규 호스트 등록과 공개 원본 폐기 후 복구는 미검증이다.

## 목적과 범위

[현재 구성](../../README.md#현재-구성)의 공개 서비스는 이미 Bunny를 사용한다. 운영 중인 호스트는 [운영 상태 확인](#운영-상태-확인)부터 진행한다. Crossplane이 이미 관리하는 Pull Zone에 호스트를 등록할 때만 [호스트 등록](#호스트-등록)을 따른다.

## 사전 조건

- 운영 점검에는 `bunny` 네임스페이스 조회 권한과 해당 Pull Zone으로 범위를 제한한 Bunny 조회용 API 키가 필요하다.
- 원본을 준비할 때는 AWS SSM에 `SecureString`을 등록할 권한이 필요하다.
- 호스트를 등록할 때는 Bunny 인증서 발급 권한과 DNS 변경 권한이 필요하다. [호스트 등록](#호스트-등록)의 기존 Pull Zone 조건을 먼저 확인한다.

## 절차

### 운영 상태 확인

1. [Bunny Application](../../networking/bunny/application.yaml)의 `spec.source.helm.valuesObject.zones`에서 대상 서비스의 `hostnameStage`가 `managed`인지 확인한다. `pullzoneId`를 Bunny에서 조회한 해당 서비스의 Pull Zone ID와 대조한다. 이 값은 `Shield`의 `crossplane.io/external-name`이다.
2. `ExternalSecret`의 `Ready`를 확인한다. Crossplane이 `pullzoneRef`를 해석한 뒤 `Pullzone`, `Edgerule`, `Shield`, `RatelimitRule`, `Hostname`의 `Ready`와 `Synced`가 모두 `True`인지 확인한다. 공개 HTTPS 응답과 HTTP 리디렉션을 확인한다.
3. 해당 Pull Zone에 조회 권한이 있는 범위 제한 API 키로 Bunny에서 `Basic` 요금제와 WAF 설정을 직접 확인한다. Crossplane은 Bunny가 자동 생성한 `Shield`를 조회만 한다. WAF의 활성화 여부와 `mode`, `logHeaders`를 [차트](../../charts/bunny/templates/zones.yaml)와 대조한다.
4. WAF 규칙 `930120`이 정상 Google OAuth 콜백을 차단해 다음 두 경로의 HTTPS `GET` 요청만 WAF 검사에서 제외한다. Bunny에서 서비스별 [공개 호스트](../../README.md#현재-구성)와 경로, 메서드가 모두 일치할 때만 `DisableWAF`를 적용하는지 확인한다.
   - [`domain-backend`](../../projects/domain-backend/prod/values.yaml)의 `GET /auth/oauth/google/callback`
   - [`honami`](../../projects/honami/prod/values.yaml)의 `GET /api/auth/callback/google`
5. 각 서비스의 `bunny.googleOAuthCallbackPath`를 위 경로와 대조한다. [CI 검사](../../charts/bunny/tests/check.py)는 서비스 설정과 별도로 승인 목록을 두고 렌더링한 WAF 예외의 서비스, 호스트, 경로와 메서드를 검증한다.
6. WAF 예외는 요청 제한을 해제하지 않는다. [Pull Zone별 IP 요청 한도](../../README.md#현재-구성)는 `RatelimitRule`에서 확인한다. 앱 자체의 요청 제한은 각 서비스에서 별도로 확인한다.

### 원본 준비

1. [공급자 설치](bunny-provider.md) 절차에 따라 `bunny` 네임스페이스의 `ProviderConfig`와 CDN 공급자 상태를 확인한다. [Shield 요금표](https://bunny.net/shield/)에서 `Basic`의 요청 한도와 초과 비용을 확인한다.
2. [Gateway](../../networking/gateway/gateway.yaml)의 서비스별 Bunny 리스너에서 공개 호스트의 인증서를 확인한다. Bunny가 [요청 Host와 같은 이름으로 TLS 인증서를 검증](https://bunny.net/docs/cdn/security/origin-tls#sni)하므로 원본용 A 레코드를 만들지 않는다.
3. AWS SSM의 `/infrastructure/bunny/origin/url`에 HTTPS 원본 주소를 `SecureString`으로 등록한다. 호스트에는 새 LB의 IPv4 주소를 쓴다. 포트는 `9443`으로 지정하고 끝에 빗금을 붙이지 않는다. 이 주소를 공개 DNS, Git, 작업 로그에 남기지 않는다.
4. `/infrastructure/bunny/origin/<project>/verify`에 서비스마다 다른 무작위 키를 `SecureString`으로 등록한다. 공백 없이 출력 가능한 ASCII 문자 32자 이상을 쓴다. [원본 인증 설정](../../networking/gateway/bunny-origin-auth.yaml)의 `ExternalSecret`이 같은 경로에서 키를 읽는지 확인한다. Gateway가 `X-Origin-Verify`를 검증한 뒤 앱에 전달하기 전에 제거하는지 확인한다.

### 호스트 등록

호스트 등록이나 ArgoCD 동기화 전에 `bunny` 네임스페이스에서 Crossplane이 `squarekr-<project>`라는 `Pullzone`을 이미 관리하는지 확인한다. 이 리소스의 `crossplane.io/external-name`이 Bunny에서 조회한 대상 Pull Zone ID와 일치하고 `Ready`와 `Synced`가 모두 `True`일 때만 진행한다.

`pullzoneId`는 조회 전용 `Shield`의 외부 ID만 지정한다. 이 값으로 기존 Pull Zone을 Crossplane 관리 대상으로 가져올 수 없다. [차트](../../charts/bunny/templates/_helpers.tpl)가 `Pullzone`에 `[Observe, Create, Update]`를 허용하므로 동기화하면 새 Pull Zone이 생길 수 있다. 기존 Pull Zone을 가져오거나 새로 만들어야 하면 여기서 중단한다. 두 절차 모두 미검증이다.

1. [서비스 배포 규칙](../../projects/AGENTS.md)에 따라 기존 `fileParameters`와 `zones`가 같은 서비스를 가리키는지 확인한다. `pullzoneId`에는 앞에서 확인한 고유한 양의 정수 ID만 쓴다. 임의의 ID나 다른 서비스의 ID를 넣지 않는다. `hostnameStage`는 `"off"`로 시작한다. 각 단계의 Git 변경을 ArgoCD로 동기화한다.
2. [운영 상태 확인](#운영-상태-확인)에서 `hostnameStage`와 `Hostname`, 공개 호스트 응답을 제외한 항목을 점검한다. 기본 `b-cdn.net` 주소로 보낸 요청이 원본에 도달하지 않는지 확인한다.
3. 대상 서비스의 `hostnameStage`를 `attach`로 지정한다. 기존 서비스 CNAME은 유지한다. `Hostname`의 외부 ID를 확인한다. 이 단계에서 공급자는 호스트만 생성하고 인증서를 변경하지 않는다.
4. [Bunny 인증서 사전 발급](https://bunny.net/docs/cdn/seamless-migration)에서 호스트별로 검증 방법 하나를 선택한다. 기존 인증서의 발급 방식은 웹 호스트 두 개가 DNS 검증이고 API 호스트 두 개가 HTTP 검증이다.
   - DNS 검증은 `requestExternalDnsCertificate`가 지정한 TXT 값을 추가한다. 공개 DNS에서 값을 확인한 뒤 `completeExternalDnsCertificate`를 호출한다.
   - HTTP 검증은 해당 호스트에서 `requestExternalHttpCertificate`가 지정한 경로와 정확히 일치하는 `GET` 요청에만 검증 본문을 반환한다. 외부에서 본문을 확인한 뒤 `completeExternalHttpCertificate`를 호출한다.
5. 해당 호스트의 인증서 발급과 `Hostname.status.atProvider.tlsEnabled`가 `true`인지 확인한다. 검증용으로 추가한 TXT 값이나 임시 HTTP 응답 규칙을 즉시 제거한다. `hostnameStage`를 `managed`로 바꾼다. `forceSsl`과 `tlsEnabled`가 모두 `true`인지 확인한다. 다음 갱신부터 Bunny가 HTTP 검증을 사용한다.
6. DNS 변경 전에 `curl --connect-to`로 서비스 호스트를 Pull Zone 도메인에 연결한다. 공개 호스트의 TLS 인증서와 HTTP 리디렉션을 확인한다. 원본 인증 키와 원본 주소가 응답 헤더나 본문에 없는지 확인한다. 위조한 `CF-Connecting-IP`와 `X-Origin-Verify`를 Bunny가 교체하는지 확인한다. 격리한 원본에서 인증서 불일치와 잘못된 키를 각각 거부하는지 확인한다.
7. 웹의 `/_next/static/*` 파일을 익명으로 두 번 요청해 캐시 적중을 확인한다. 같은 URL에 `Cookie`와 `Authorization`을 각각 추가해 원본 도달을 확인한다. 쿼리가 다른 요청과 동적 요청도 확인한다. API에서는 정적 파일 경로 차단과 나머지 요청의 캐시 우회를 확인한다.
8. 기존 DNS 값을 보관한다. 검증한 서비스의 DNS 전용 CNAME을 Pull Zone 도메인으로 바꾼다. 루트 도메인에는 CNAME 평탄화를 적용한다. 외부에서 HTTPS와 서비스 응답을 다시 확인한다.

## 검증

[운영 상태 확인](#운영-상태-확인)의 모든 항목을 다시 점검한다. 공개 DNS가 대상 Pull Zone을 가리키는지 확인한다. 루트 도메인은 CNAME 평탄화를 고려해 DNS 설정과 외부 HTTPS 응답을 함께 확인한다.

## 롤백

공개 원본 폐기 후 복구는 미검증이다.

- 장애가 발생하면 해당 서비스의 마지막 정상 설정을 Git에서 복원한다. ArgoCD 동기화 후 원본 응답과 공개 HTTPS 요청을 확인한다. Bunny 원본 IP를 DNS에 공개하지 않는다.
- `hostnameStage`를 `"off"`로 바꿔도 기존 호스트는 남는다. ArgoCD는 자동 정리를 하지 않는다. 이 [차트](../../charts/bunny/templates/_helpers.tpl)는 외부 리소스의 `managementPolicies`에 `Delete`를 넣지 않는다.

## 관련 문서

- [Bunny 차트 입력값과 로컬 검증](../../charts/bunny/README.md)
- [Bunny 원본 접근 대역 갱신](bunny-origin-nsg.md)
- [새 클러스터의 원본과 DNS 변경](new-cluster.md#5-원본과-dns-변경)
