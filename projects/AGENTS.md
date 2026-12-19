# 서비스 배포

- Helm 값은 `charts/app/values.yaml`, `{service}/values.yaml`, `{service}/{env}/values.yaml` 순서로 덮어쓴다. 각 파일에는 앞 단계와 다른 값만 쓴다.
- 이미지는 `linux/arm64` manifest를 포함해야 한다. 워커 노드가 ARM인 `VM.Standard.A1.Flex`다.

## 새 서비스나 환경 추가

1. 서비스 시크릿을 SSM `/{env}/{service}/` 아래에 넣는다. 절차는 [서비스 시크릿 등록](../docs/runbooks/service-secrets.md) 런북에 있다.
2. DB가 필요하면 PostgreSQL 런북의 [서비스 DB 추가](../docs/runbooks/postgresql-service-db.md) 절차를 먼저 수행한다.
3. `{service}/{env}/values.yaml`을 만든다.
4. 새 도메인으로 외부에 노출하면 루트 [AGENTS.md](../AGENTS.md)의 "함께 바꿀 것" 표에서 새 도메인 행을 따른다. Gateway listener는 `projects/` 밖의 `networking/gateway/gateway.yaml`에 있다.

## 서비스나 환경 제거

디렉터리만 지우면 리소스가 남아 계속 트래픽을 받는다. [서비스 제거 런북](../docs/runbooks/remove-service.md)을 따른다.
