# 서비스 DB 추가

## 목적과 범위

서비스마다 전용 역할과 그 역할이 소유한 DB를 만든다. 현재 서비스 DB와 역할은 [README의 PostgreSQL 적용 구성](../../README.md#postgresql-적용-구성)에 있다.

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

`garm`이면 다른 역할의 접속을 막는다. 모니터링 역할도 접속할 수 없으므로 3단계와 4단계는 건너뛴다.

```sql
REVOKE ALL ON DATABASE garm FROM PUBLIC;
```

### 2. 접속 정보 저장

접속 정보를 서비스 SSM 경로 `/{env}/{service}/` 아래 SecureString으로 저장한다. 키 이름은 서비스가 읽는 환경변수 이름을 따른다. 여러 값을 한 번에 올릴 때는 [서비스 시크릿 등록](service-secrets.md) 절차를 쓴다. `garm`의 접속 정보는 `/infrastructure/garm/config.toml`에 넣는다.

### 3. Datadog 스키마

`<db>`에 접속해 PostgreSQL 설치 런북의 [Datadog DBM 역할](postgresql-install.md#7-datadog-dbm-역할) 단계 SQL을 실행한다. 이때 `CREATE ROLE`, `\password`, `GRANT pg_monitor`는 건너뛴다.

### 4. Datadog Agent 설정

새 호스트에 Agent가 없으면 부트스트랩 뒤 [Datadog 호스트 Agent](postgresql-install.md#9-datadog-호스트-agent)를 설치한 뒤 이 단계를 수행한다. 호스트의 `/etc/datadog-agent/conf.d/postgres.d/conf.yaml`에서 `database_autodiscovery.include`에 `<db>$`를 추가한다. `sudo systemctl restart datadog-agent`를 실행한다. PostgreSQL 설치 런북의 [Datadog 호스트 Agent](postgresql-install.md#9-datadog-호스트-agent) 단계에 있는 설정 예시도 같이 고친다.

### 5. 현재 구성 갱신

[README의 PostgreSQL 적용 구성](../../README.md#postgresql-적용-구성) 표에 DB와 역할을 추가한다.

## 관련 문서

- [PostgreSQL 설치 런북](postgresql-install.md)
- [서비스 시크릿 등록 런북](service-secrets.md)
