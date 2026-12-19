# 서비스 시크릿 등록

## 목적과 범위

서비스 시크릿은 `/{env}/{service}/{KEY}` 경로의 SSM SecureString으로 둔다.

## 절차

### 1. `.env` 업로드

`.env` 파일을 한 번에 올릴 때는 다음 스크립트를 사용한다.

```bash
PREFIX=/dev/notification-backend ENV_FILE=.env scripts/env-to-ssm.sh
```
