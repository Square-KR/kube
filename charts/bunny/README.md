# Bunny CDN 차트

서비스별로 원본 인증용 `ExternalSecret`과 Crossplane의 `Pullzone`, `Shield`, `RatelimitRule`, `Edgerule`을 렌더링한다. 호스트 등록 단계에 따라 `Hostname`도 렌더링한다. 운영 점검과 호스트 등록, 복구는 [Bunny CDN 서비스 전환](../../docs/runbooks/bunny.md)을 따른다.

## 입력값

[Bunny Application](../../networking/bunny/application.yaml)의 `spec.source.helm`에서 [차트 기본값](values.yaml)을 덮어쓴다.

| 입력 | 내용 |
|---|---|
| `fileParameters`의 `projects.<project>` | `projects/<project>/prod/values.yaml`의 내용이다. `route.hostnames`에 호스트 하나를 선언한다. `bunny.profile`은 `web` 또는 `api`다 |
| 서비스별 `bunny.googleOAuthCallbackPath` | 선택 항목이다. 생략하면 차트는 WAF 예외를 만들지 않는다. [승인한 두 서비스](../../docs/runbooks/bunny.md#운영-상태-확인)의 정확한 콜백 경로로 보내는 HTTPS `GET` 요청만 예외로 허용한다 |
| `valuesObject.zones.<project>.pullzoneId` | 기존 Pull Zone의 고유한 양의 정수 ID다. 조회 전용 `Shield`의 외부 ID로만 쓴다 |
| `valuesObject.zones.<project>.hostnameStage` | `"off"`는 `Hostname`을 생략한다. `attach`는 조회와 생성만 허용한다. `managed`는 갱신도 허용하고 TLS와 HTTPS 리디렉션을 켠다 |

## 로컬 검증

저장소 루트에서 `python3 -B charts/bunny/tests/check.py`로 현재 설정과 세 단계의 렌더링 결과를 검사한다. `scripts/check-invariants.sh`로 서비스 선언과 라우트, 원본 인증 설정을 대조한다. 두 검사에는 `helm`과 `yq`가 필요하다.
