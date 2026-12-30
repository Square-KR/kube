# Bunny CDN 서비스 전환

웹 호스트 두 개는 DNS 검증으로, API 호스트 두 개는 HTTP 검증으로 인증서를 발급받았다. 공개 원본 폐기 후 복구는 미검증이다. [ArgoCD 설정](../../networking/bunny/application.yaml)의 `spec.source.helm.valuesObject.zones`에서 서비스별로 `hostnameStage`를 바꾼다. 각 단계에서 Git 변경을 ArgoCD로 동기화한다. 서비스 CNAME은 마지막 단계에서 한 호스트씩 바꾼다.

## 원본 준비

1. [공급자 설치](../bunny-platform/README.md) 절차에 따라 `bunny` 네임스페이스의 `ProviderConfig`와 CDN 공급자 상태를 확인한다. [Shield 요금표](https://bunny.net/shield/)에서 `Basic`의 요청 한도와 초과 비용을 확인한다.
2. [Gateway](../../networking/gateway/gateway.yaml)의 서비스별 Bunny 리스너에서 공개 호스트의 인증서를 확인한다. Bunny가 [요청 Host와 같은 이름으로 TLS 인증서를 검증](https://bunny.net/docs/cdn/security/origin-tls#sni)하므로 원본용 A 레코드를 만들지 않는다.
3. AWS SSM의 `/infrastructure/bunny/origin/url`에 HTTPS 원본 주소를 `SecureString`으로 등록한다. 호스트에는 새 LB의 IPv4 주소를 쓴다. 포트는 `9443`으로 지정하고 끝에 빗금을 붙이지 않는다. 이 주소를 공개 DNS, Git, 작업 로그에 남기지 않는다.
4. `/infrastructure/bunny/origin/<project>/verify`에 서비스마다 다른 무작위 키를 `SecureString`으로 등록한다. 공백 없이 출력 가능한 ASCII 문자 32자 이상을 쓴다. Gateway가 같은 경로에서 키를 읽고 `X-Origin-Verify`를 검증한 뒤 앱에 전달하기 전에 제거하는지 확인한다.

## 전환 순서

1. 서비스별 `pullzoneId`에 기존 Pull Zone의 숫자 ID를 지정한다. Crossplane은 이 값을 `Shield`의 `crossplane.io/external-name`으로 사용한다. `ExternalSecret`의 `Ready`를 확인한다. Crossplane이 `pullzoneRef`를 해석한 뒤 `Pullzone`, `Edgerule`, `Shield`, `RatelimitRule`의 `Ready`와 `Synced`가 모두 `True`인지 확인한다. ArgoCD 동기화만으로 Bunny의 설정 적용 여부를 판단하지 않는다.
2. 기본 `b-cdn.net` 주소로 보낸 요청이 원본에 도달하지 않는지 확인한다. Crossplane은 Bunny가 자동 생성한 `Shield`를 `Observe`로만 관리하므로 설정 차이를 수정하지 않는다. 해당 Pull Zone에 조회 권한이 있는 범위 제한 API 키로 Bunny에서 `Basic` 요금제와 WAF 설정을 직접 확인한다. WAF의 활성화 여부와 `mode`, `logHeaders`를 차트와 대조한다. Pull Zone별로 IP당 10초에 100건을 허용하고 초과하면 60초간 차단하는지 확인한다.
3. 대상 서비스의 `hostnameStage`를 `attach`로 지정한다. 기존 서비스 CNAME은 유지한다. `Hostname`의 외부 ID를 확인한다. 이 단계에서 공급자는 호스트만 생성하고 인증서를 변경하지 않는다.
4. [Bunny 인증서 사전 발급](https://bunny.net/docs/cdn/seamless-migration)에서 호스트별로 검증 방법 하나를 선택한다.
   - DNS 검증은 `requestExternalDnsCertificate`가 지정한 TXT 값을 추가한다. 공개 DNS에서 값을 확인한 뒤 `completeExternalDnsCertificate`를 호출한다.
   - HTTP 검증은 해당 호스트에서 `requestExternalHttpCertificate`가 지정한 경로와 정확히 일치하는 `GET` 요청에만 검증 본문을 반환한다. 외부에서 본문을 확인한 뒤 `completeExternalHttpCertificate`를 호출한다.
5. 해당 호스트의 인증서 발급과 `Hostname.status.atProvider.tlsEnabled`가 `true`인지 확인한다. 검증용으로 추가한 TXT 값이나 임시 HTTP 응답 규칙을 즉시 제거한다. `hostnameStage`를 `managed`로 바꾼다. `forceSsl`과 `tlsEnabled`가 모두 `true`인지 확인한다. 다음 갱신부터 Bunny가 HTTP 검증을 사용한다.
6. DNS 변경 전에 `curl --connect-to`로 서비스 호스트를 Pull Zone 도메인에 연결한다. 공개 호스트의 TLS 인증서와 HTTP 리디렉션을 확인한다. 원본 인증 키와 원본 주소가 응답 헤더나 본문에 없는지 확인한다. 위조한 `CF-Connecting-IP`와 `X-Origin-Verify`를 Bunny가 교체하는지 확인한다. 격리한 원본에서 인증서 불일치와 잘못된 키를 각각 거부하는지 확인한다.
7. 웹의 `/_next/static/*` 파일을 익명으로 두 번 요청해 캐시 적중을 확인한다. 같은 URL에 `Cookie`와 `Authorization`을 각각 추가해 원본 도달을 확인한다. 쿼리가 다른 요청과 동적 요청도 확인한다. API에서는 정적 파일 경로 차단과 나머지 요청의 캐시 우회를 확인한다.
8. 기존 DNS 값을 보관한다. 검증한 서비스의 DNS 전용 CNAME을 Pull Zone 도메인으로 바꾼다. 루트 도메인에는 CNAME 평탄화를 적용한다. 외부에서 HTTPS와 서비스 응답을 다시 확인한다.

## 복구

- 기존 LB를 해제하기 전에는 이전 경로로 HTTPS와 원본 응답을 확인한 뒤 해당 호스트의 CNAME을 복원한다. DNS 캐시가 만료될 때까지 두 경로를 유지한다.
- 기존 LB를 해제한 뒤에는 CNAME만 되돌려도 CloudFront가 원본에 연결할 수 없다. Bunny 경로를 유지한다. [CloudFront 복구 조건](../../docs/runbooks/cloudfront.md#롤백)에 따라 별도 원본을 준비한다. 해제한 IP를 재사용하거나 Bunny 원본 IP를 DNS에 공개하지 않는다.
- `hostnameStage`를 `"off"`로 바꿔도 기존 호스트는 남는다. ArgoCD 자동 정리와 Crossplane의 외부 리소스 삭제 권한을 꺼 두었다.

## 로컬 검증

저장소 루트에서 `python3 -B charts/bunny/tests/check.py`를 실행한다. `helm`과 `yq`가 필요하다.
