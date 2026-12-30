# 서비스 배포

- Helm 값은 `charts/app/values.yaml`, `{service}/values.yaml`, `{service}/{env}/values.yaml` 순서로 덮어쓴다. 각 파일에는 앞 단계와 다른 값만 쓴다.
- 이미지는 `linux/arm64` manifest를 포함해야 한다. 워커 노드가 ARM인 `VM.Standard.A1.Flex`다.
- 이 저장소는 공개다. 외부 서비스의 계정 ID, 클라이언트 ID, 키 ID, 버킷 이름은 비밀이 아니어도 `values.yaml`에 쓰지 않고 SSM에 넣는다. `values.yaml`의 `env`에는 공개 주소와 동작 설정만 둔다.

## 새 서비스나 환경 추가

1. 서비스 시크릿을 SSM `/{env}/{service}/` 아래에 넣는다. 절차는 [서비스 시크릿 등록](../docs/runbooks/service-secrets.md) 런북에 있다.
2. DB가 필요하면 PostgreSQL 런북의 [서비스 DB 추가](../docs/runbooks/postgresql-service-db.md) 절차를 먼저 수행한다.
3. `{service}/{env}/values.yaml`을 만든다.
4. 새 도메인으로 외부에 노출하면 루트 [AGENTS.md](../AGENTS.md)의 "함께 바꿀 것" 표에서 새 도메인 행을 따른다. Gateway listener는 `projects/` 밖의 `networking/gateway/gateway.yaml`에 있다.

CloudFront 공개 앱은 [공개 호스트 등록](../docs/runbooks/cloudfront.md#공개-호스트-등록) 순서를 따른다. `prod/values.yaml`에 443 복구 라우트와 8443 원본 라우트, [프로젝트별 정책](../docs/cloudfront-migration.md#프로젝트별-설정)을 함께 둔다. 같은 PR에서 중앙 Application의 `fileParameters`와 배포의 `hosts`를 맞춘다.

## 서비스나 환경 제거

디렉터리만 지우면 리소스가 남아 계속 트래픽을 받는다. [서비스 제거 런북](../docs/runbooks/remove-service.md)을 따른다. CloudFront를 쓰는 서비스는 배포를 공유하는 다른 호스트가 있는지 먼저 확인한다.
