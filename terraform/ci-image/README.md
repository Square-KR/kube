# OCI 검사 러너 이미지 준비

이미지 제작은 일회용 빌더에서만 수행한다. 풀 운영과 작업 종료 확인은 [러너 런북](../../docs/runbooks/garm.md)을 따른다.

## Terraform 적용 순서

기존 원격 state에서 계획을 확인한다. 청구 통화 기준 월 예산 정수인 `ci_monthly_budget`과 경보 수신 주소 `ci_budget_recipient`를 Git 밖에서 전달한다. 수신 주소는 원격 state에도 남는다. 실제 비용이 예산의 25%, 50%, 100%에 이르면 알린다. 경보는 VM 생성을 차단하지 않는다.

처음에는 `ci_runner_image_id`를 생략한다. 공급자 계정에 조회와 종료만 허용한다. 이미지 검증 후 승인한 이미지 ID를 설정하고 IAM 변경 계획을 확인한다. 신규 생성을 중단하려면 이 값을 다시 생략하고 변경을 적용한다.

## 이미지 만들기

1. 서울 리전의 Canonical Ubuntu 24.04 LTS AMD64 원본을 고른다. 이미지 호환 목록에 `VM.Standard.E6.Flex`와 `VM.Standard.E5.Flex`가 모두 있고 최소 부트 볼륨이 50GB 이하여야 한다.
2. 이미지 생성용 온디맨드 빌더를 부트 볼륨 50GB로 만든다. 러너 풀의 온디맨드 설정은 유지한다. SSH 키, OCI API 키, GitHub 토큰을 넣지 않는다. [Node.js 24.22.1 체크섬](https://nodejs.org/dist/v24.22.1/SHASUMS256.txt)의 서명을 검증하고 `node-v24.22.1-linux-x64.tar.xz`의 해시를 `NODE_SHA256`으로 전달한다.
3. 빌더에서 root로 `bash prepare.sh`를 한 번 실행한다. 스크립트는 빌더의 SSH 호스트 키와 cloud-init 상태를 지운다. 성공하면 재부팅하지 않고 종료한다.
4. 빌더에서 CI 전용 커스텀 이미지를 만든다. 두 사양의 호환성과 최소 볼륨을 다시 확인한다. 원본과 결과 이미지 ID는 비공개 작업 기록에 남긴다. 이미지 생성이 끝나면 빌더와 부트 볼륨을 삭제한다. 승인한 결과만 Terraform의 `ci_runner_image_id`에 지정한다.

## GARM 풀에 설치 스크립트 연결

GitHub JIT를 켜고 콜백과 메타데이터에 HTTPS를 쓴다. GARM `v0.2.2` 풀의 기존 extra specs에 아래 JSON을 병합한다. 이 디렉터리에서 실행한다.

```bash
jq -n --rawfile pre pre-install.sh --rawfile install runner-install.sh.tmpl '{
  disable_updates: true,
  enable_boot_debug: false,
  pre_install_scripts: {"guard.sh": ($pre | @base64)},
  runner_install_template: ($install | @base64)
}'
```

공급자는 기본 계정 `runner`에 sudo 권한을 설정한다. `pre-install.sh`는 이 권한과 보조 그룹을 제거하고 일반 사용자의 OCI 메타데이터 접근을 차단한다. 설치 템플릿은 GARM 기본 래퍼를 건너뛴다. 설치 파일의 소유자가 바뀌지 않았거나 JIT가 꺼졌거나 부팅 디버그가 켜지면 작업을 시작하지 않는다. 부팅 중 갱신을 끄므로 보안 업데이트를 반영할 때 이미지를 다시 만든다.

시험 VM에서 `runner`로 `sudo -n true`와 OCI 메타데이터 요청이 실패하는지 확인한다. `DOCKER_HOST=unix:///var/lib/github-runner/.docker/run/docker.sock docker info`에서 `rootless`를 확인한다. 운영망 접근 차단과 cloud-init 로그의 토큰 노출 여부를 확인한다. 세 번 부팅해 Docker 준비 시간이 120초를 넘으면 풀 전환을 보류한다.
