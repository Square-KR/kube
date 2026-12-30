# CloudFront 캐시와 WAF의 GitOps 전환

| 항목 | 내용 |
|---|---|
| 일시 | 2026-12-30 13:18 ~ 13:25 KST |
| 유형 | 작업 |
| 대상 | 기존 CloudFront 배포 두 개와 웹 ACL 두 개 |
| 상태 | 완료 |

## 요약

[공개 서비스 전환](2026-12-30-cloudfront-cutover.md) 이후 웹의 정적 파일도 원본까지 전달되고 있었다. [프로젝트별 정책](../cloudfront-migration.md#프로젝트별-설정)을 도입해 두 웹의 공개 빌드 파일만 캐시했다. 기존 WAF 규칙은 유지했다.

## 영향

조정 작업이 첫 갱신 때 권한 오류를 반환했다. IAM 권한을 추가로 넓히지 않고 정기 실행에서 함수를 게시했다. 이어 CloudFront가 필수 필드가 빠진 캐시 설정을 거부했다. 이때 기존 기본 경로는 그대로 응답했다.

## 조치

| 커밋 | 내용 |
|---|---|
| `7ff3795` | 중앙 chart, WAF 컨트롤러, 캐시 조정 작업과 프로젝트별 정책을 추가했다 |
| `ba9a12f` | CloudFront가 요구하는 스트리밍과 서명 설정을 명시했다 |
| `77b4427` | 필드 암호화 ID와 Lambda 연결 목록의 빈 값을 명시했다 |

- 컨트롤러별 IAM 사용자 두 개를 만들었다. OKE NAT에서 기존 자원만 읽도록 시작했다. ACL 인수와 변경 범위 확인 후 갱신 권한을 적용했다. 키는 SSM SecureString과 ExternalSecret으로 공급했다.
- `cloudfront-verify-first`, `cloudfront-verify-publish`, `cloudfront-verify-reconcile` 임시 Job으로 조회와 반영을 확인하고 세 Job을 삭제했다.
- 수정한 조정 코드를 `mllm.kr`에 먼저 실행했다. 이후 클러스터의 CronJob이 공유 배포를 갱신했다.

## 검증

- 두 배포 모두 `Deployed`, 정액제는 `FREE`와 `ACTIVE`였다. 수정 후 조정 코드를 다시 실행했을 때 함수와 캐시 모두 변경할 항목이 없었다.
- 두 웹에서 서로 다른 테스트 쿠키로 같은 정적 파일을 요청했다. 첫 응답은 `Miss`, 다음 응답은 `Hit`였다. 응답 본문이 일치했고 `Set-Cookie`는 없었다. 웹 파일을 API 호스트로 요청하면 404를 반환했다.
- HTML, 헬스체크, 도메인 목록, 비로그인 세션 조회는 반복 요청해도 캐시를 사용하지 않았다. 도메인 API의 CORS 사전 요청도 통과했다. 실제 사용자 로그인과 결제는 시험하지 않았다.
- 두 웹 ACL의 규칙과 기본 동작이 기존 AWS 설정과 일치했다. ACK 리소스 두 개의 `Ready`와 `ACK.ResourceSynced` 조건은 모두 참이었다.
