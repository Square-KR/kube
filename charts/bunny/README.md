# Bunny CDN 서비스 정책

[ArgoCD 설정](../../networking/bunny/application.yaml.disabled)은 기본 수집 대상에서 제외한다. `zones`의 기본값은 빈 맵이다. 이 상태에서는 차트가 리소스를 만들지 않는다.

## 서비스 등록

1. `bunny` 네임스페이스의 `ProviderConfig` 이름이 `bunny`인지 확인한다. 설치한 CDN CRD에 `origin.urlSecretRef`, `actions[].parameter2SecretRef`, `pullzoneRef`가 있어야 한다.
2. AWS SSM에 원본 HTTPS 주소와 서비스별 인증 헤더 값을 SecureString으로 등록한다. 경로는 `/infrastructure/bunny/origin/url`과 `/infrastructure/bunny/origin/<project>/verify`다. 원본은 유효한 인증서와 호스트별 인증 정책을 갖춰야 한다. 운영 CloudFront 전용 포트와 키는 그대로 둔다.
3. 격리된 원본에서 먼저 검증한다. 기존 서비스 설정의 `route.hostnames`와 `cloudfront` 정책을 입력으로 사용한다. 예시처럼 서비스 하나를 선택하고 호스트 연결을 끈다.
4. 호스트 연결 전에는 기본 도메인이 차단되는지 확인한다. 리소스 생성 순서만으로 외부 설정 적용 완료를 보장할 수 없다.
5. 격리된 실증용 호스트에서 위조 헤더 교체, TLS 검증 실패 시 차단, 캐시 우회와 Shield 적용을 확인한다. 익명 요청으로 정적 파일을 캐시한 뒤 같은 URL에 Cookie와 Authorization을 각각 보내 원본 도달 여부를 확인한다.
6. 운영 DNS와 인증서 검증 계획을 승인한 다음에만 `attachHostname`을 켠다. 실제 ArgoCD 등록에는 설정 파일 이름을 `application.yaml`로 바꾸는 별도 변경이 필요하다.

```yaml
zones:
  domain-frontend:
    attachHostname: false
```

## 기존 정책과의 차이

- 서비스별 Pull Zone에서 IP당 5분에 3,000건을 허용한다. 여러 서비스의 요청을 합산하지 않는다.
- 웹의 `/_next/static/*`에서만 캐시를 허용한다. 쿠키나 인증 헤더가 있으면 원본으로 전달한다. 캐시 키에 쿼리를 포함한다.
- API는 캐시를 우회하고 정적 파일 경로를 차단한다. 차단 상태 코드는 CloudFront와 다를 수 있다.
- `CF-Connecting-IP` 값은 Bunny의 방문자 IP 변수다. 공급자의 두 번째 액션 인수는 모두 Secret 참조이므로 ExternalSecret 템플릿이 이 변수도 함께 제공한다.

## 중단과 정리

공개 트래픽을 기존 경로로 돌리고 새 요청이 없는지 확인한다. `zones`에서 항목을 제거해도 자동 정리되지 않는다. 외부 리소스의 삭제 권한을 관리 정책에서 제외했다. 실증이 끝나면 임시 리소스의 소유권을 확인하고 외부 호스트, 규칙, Shield, Pull Zone 순서로 정리한다. 마지막으로 해당 CR과 임시 Secret을 정리한다.
