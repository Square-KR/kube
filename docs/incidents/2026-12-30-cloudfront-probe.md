# CloudFront 서울 엣지와 Cloudflare 경유 시간 측정

| 항목 | 내용 |
|---|---|
| 일시 | 2026-12-30 10:51 ~ 11:00 KST |
| 유형 | 작업 |
| 대상 | 웹과 API의 공개 헬스체크 |
| 상태 | 완료 |

## 요약

한국 회선 한 곳에서 CloudFront Free와 AWS WAF를 거쳐 기존 헬스체크에 접속했다. 새 연결의 API 첫 응답 시간 중앙값은 기존 경로에서 683.4ms, CloudFront를 추가한 경로에서 85.2ms였다. CloudFront에서 Cloudflare로 보낸 요청은 모두 서울에서 처리됐다.

## 영향

운영 DNS, OCI 로드 밸런서, NSG, OKE 설정은 바꾸지 않았다. 기존 Cloudflare 프록시를 유지했으므로 CloudFront에서 OCI 로드 밸런서로 직접 연결할 때의 지연은 측정하지 않았다.

## 조치

- AWS에 임시 CloudFront 배포, WAF 웹 ACL, CloudFront 함수를 만들었다. PricingPlanManager에서 구독 등급 `FREE`와 상태 `ACTIVE`를 확인했다.
- WAF에 경로 일치 규칙을 넣었을 때 AWS가 Free 구독을 거절했다. 경로 제한을 CloudFront 함수로 옮기고 WAF에서 한국 요청 허용과 IP별 5분당 300건 제한을 설정했다.
- 캐시 정책은 `Managed-CachingDisabled`를 사용했다. 웹과 API의 헬스체크 외에 OCI 서울 리전의 인증 없는 `/20160918/regions` 요청을 대조군으로 보냈다. 이 경로는 HTTP 401을 반환해 서비스 비교에서 제외했다.

## 검증

`curl -4`로 같은 회선에서 경로별로 새 연결 11회와 첫 요청 뒤 연결을 재사용한 요청 10회를 측정했다. 표의 수치는 요청 시작부터 첫 바이트까지 걸린 시간의 중앙값이다.

| 경로 | 기존 새 연결 | CloudFront 새 연결 | 기존 연결 재사용 | CloudFront 연결 재사용 |
|---|---:|---:|---:|---:|
| 웹 `/api/health` | 659.3ms | 91.2ms | 347.7ms | 45.9ms |
| API `/actuator/health` | 683.4ms | 85.2ms | 331.1ms | 40.2ms |

- 새 연결로 보낸 헬스체크 44건은 모두 HTTP 200을 반환했다. 기존 경로의 `CF-Ray`는 22건 모두 `LAX`였다.
- CloudFront를 거친 22건은 모두 `X-Amz-Cf-Pop`이 `ICN80-P3`, `CF-Ray`가 `ICN`이었다. `X-Cache`는 `Miss from cloudfront`, `CF-Cache-Status`는 `DYNAMIC`이었다.
- 두 경로의 웹과 API 응답을 각각 한 번 더 받아 본문 해시가 일치하는지 확인했다. 허용 목록에 없는 루트 경로는 HTTP 403을 반환했다.
- 측정 후 CloudFront 배포를 비활성화하고 Free 구독을 취소했다. 배포, 웹 ACL, 함수를 삭제한 뒤 AWS API에서 활성 구독과 배포, CloudFront용 웹 ACL, 테스트 함수가 모두 0개임을 확인했다.
