<!--
제목은 `type(scope): subject` 형식으로 씁니다. 예시는 `fix(networking): pin envoy traffic policy`입니다.
type은 feat, fix, refactor, chore, docs, ci 중 하나입니다. scope는 바꾼 최상위 디렉터리이고, 여러 디렉터리를 바꾸면 생략합니다.
제목은 squash merge 커밋 제목이 됩니다.
본문은 리뷰어가 1분 안에 읽는 요약입니다. 한국어 존댓말로 40줄 이내로 쓰고, 해당하지 않는 절은 지웁니다.
로그, 실행 기록, 긴 표는 PR 댓글에 두고 본문에서 링크합니다. 작성 규칙은 docs/README.md를 따릅니다.
-->

## Why

<!-- 왜 바꾸는지 결론부터 씁니다. 근거가 로그, 지표, 기록이면 수치와 기간과 링크를 함께 씁니다. -->

## What changed

<!-- 바뀐 동작을 파일 경로나 리소스 이름과 함께 씁니다. 함께 고친 README "현재 구성", 런북, 기록, backlog도 씁니다. -->

## Scope

<!-- 이 PR이 다루지 않는 것과 뒤따르는 PR을 씁니다. -->

## Tradeoffs

<!-- 리뷰어가 물어볼 만한 대안 중 고르지 않은 것과 그 이유만 씁니다. -->

## Blast Radius

<!--
ArgoCD sync만으로 반영되는지 씁니다. 아니면 머지 전후에 GitOps 밖에서 할 일을 씁니다. Terraform apply, ArgoCD helmfile apply, CRD 수동 적용, 호스트나 OCI 콘솔 작업이 해당합니다.
AGENTS.md "불변 조건"에 닿는지, 다시 시작되는 컴포넌트와 예상 중단 시간을 씁니다. Terraform이 replace나 destroy를 하면 대상과 이유를 씁니다.
되돌리는 방법을 씁니다. 되돌릴 수 없으면 그 사실을 씁니다.
머지 후 확인할 로그나 지표를 씁니다.
-->

## Verification

<!-- 실제로 실행한 명령과 결과만 씁니다. 실행하지 않은 검사는 쓰지 않습니다. -->
