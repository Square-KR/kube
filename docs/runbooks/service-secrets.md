# 서비스 시크릿 등록

## 목적과 범위

서비스 시크릿은 `/{env}/{service}/{KEY}` 경로의 SSM SecureString으로 둔다.

## 절차

### 1. `.env` 업로드

다음 명령은 운영 SSM 경로에서 기존 값을 덮어쓴다. 실행 전에 AWS 계정, 대상 경로, 저장소 밖에 둔 운영용 `.env.prod` 파일을 확인한다.

```bash
PREFIX=/prod/notification-backend ENV_FILE="$HOME/.config/squarek8s/notification-backend.env.prod" scripts/env-to-ssm.sh
```
