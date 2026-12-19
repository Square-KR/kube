# 서비스 DB 추가

## 목적과 범위

서비스마다 전용 역할과 그 역할이 소유한 DB를 만든다. 현재 서비스 DB는 `square_notification`(역할 `notification_backend`)과 `honami`(역할 `honami`)다.

## 절차

### 1. 역할과 DB 생성

`<db>`, `<role>`을 바꿔 실행한다.

```bash
sudo -u postgres psql
```

```sql
CREATE ROLE <role> LOGIN;
\password <role>
CREATE DATABASE <db> OWNER <role>;
```

### 2. 접속 정보 저장

접속 정보를 서비스 SSM 경로 `/{env}/{service}/` 아래 SecureString으로 저장한다. 키 이름은 서비스가 읽는 환경변수 이름을 따른다. 여러 값을 한 번에 올릴 때는 [서비스 시크릿 등록](service-secrets.md) 절차를 쓴다.

### 3. Datadog 스키마

[7번 절차](postgresql-install.md#7-datadog-dbm-역할)의 SQL을 `<db>`에 접속해 실행한다. `CREATE ROLE`과 `\password`, `GRANT pg_monitor`는 건너뛴다.

### 4. Datadog Agent 설정

호스트의 `/etc/datadog-agent/conf.d/postgres.d/conf.yaml`에서 `database_autodiscovery.include`에 `<db>$`를 추가하고 `sudo systemctl restart datadog-agent`를 실행한다. [9번 절차](postgresql-install.md#9-datadog-호스트-agent)의 설정 예시도 같이 고친다.

### 5. 현재 구성 갱신

[README](../../README.md#postgresql-적용-구성)의 "적용 구성" 표에 DB와 역할을 추가한다.

## 관련 문서

- [PostgreSQL 설치](postgresql-install.md)
- [서비스 시크릿 등록](service-secrets.md)
