# OKE 업그레이드

마지막 검증일은 2026-11-19이고, 검증한 작업은 제어 플레인 `v1.36.4에서 v1.37.1로` 업그레이드와 Envoy 프록시 2개 구성에서 워커 2대 교체다. [제어 플레인 업그레이드와 워커 이미지 변경](#3-제어-플레인-업그레이드와-워커-이미지-변경) 단계의 버전과 이미지 동시 변경을 여러 minor에 걸쳐 반복하는 경우는 미검증이다.

## 목적과 범위

OKE Basic Cluster의 제어 플레인과 워커 노드를 새 Kubernetes 버전으로 올린다. Bastion, PostgreSQL, 네트워크는 다루지 않는다.

## 사전 조건

- 기존 OCI Object Storage backend로 `terraform init -backend-config=backend.hcl`을 마친 상태
- 모든 ArgoCD 앱이 `Synced/Healthy`인 상태
- 두 워커의 루트 파일시스템 사용률이 70% 미만인 상태. 디스크 사용률이 높을 때 업그레이드 중 DiskPressure가 난 사례는 [OKE Kubernetes 업그레이드 기록](../incidents/2026-10-09-oke-upgrade.md)에 있다.
- 배포 중인 모든 이미지에 `linux/arm64` manifest가 있는 상태
- `system/`, `observability/`, `bootstrap/` 컴포넌트가 목표 버전을 지원 범위에 두는 상태. 각 프로젝트의 호환성 표를 확인한다. 목표 버전을 지원하지 않는 컴포넌트는 업그레이드 전에 올린다. 먼저 올린 컴포넌트의 예는 [OKE 1.37 업그레이드와 시스템 컴포넌트 정리 기록](../incidents/2026-11-19-oke-1.37-upgrade.md)에 있다.
- 로컬 `kubectl`이 목표 버전과 minor 하나 이내인 상태

## 절차

### 1. 목표 버전과 노드 이미지 확인

```bash
oci ce cluster-options get --cluster-option-id all --profile k8s-tf \
  --query 'data."kubernetes-versions"'
oci ce node-pool-options get --node-pool-option-id all --profile k8s-tf \
  --query 'data.sources[?contains("source-name", `aarch64`)]."source-name"'
```

목표 버전과, 그 버전이 이름에 들어간 `Oracle-Linux-*-aarch64-*-OKE-*` 이미지를 고른다.

### 2. state 백업

```bash
cd terraform
terraform state pull > <저장소 밖 비공개 경로>/squarek8s-$(date +%Y%m%d).tfstate
```

### 3. 제어 플레인 업그레이드와 워커 이미지 변경

제어 플레인은 minor 버전을 하나씩 올린다. OKE 이미지를 쓰는 node pool은 이미지가 Kubernetes 버전을 정한다. 그래서 버전과 이미지를 함께 바꾼다.

`terraform/main.tf`의 `kubernetes_version`을 다음 minor의 지원 버전으로 바꾼다. `oke_image_name`은 같은 버전의 이미지로 바꾼다. plan을 저장한다.

```bash
terraform plan -out=upgrade.tfplan
```

plan에 교체(`-/+`)가 있으면 apply하지 않고 멈춘다. plan에 `oci_containerengine_cluster.main`과 `oci_containerengine_node_pool.workers`의 in-place 변경만 있으면 apply한다.

```bash
terraform apply upgrade.tfplan
```

목표 버전이 될 때까지 이 단계를 반복한다. 제어 플레인 변경에 걸린 시간과 서비스 영향은 [OKE 1.37 업그레이드와 시스템 컴포넌트 정리 기록](../incidents/2026-11-19-oke-1.37-upgrade.md)에 있다.

node pool 설정 변경은 새로 만드는 노드에만 적용된다. 기존 노드는 다음 단계에서 교체한다.

### 4. 워커 교체

이 단계는 비우는 노드의 파드를 재시작한다. 새 노드는 이미지 캐시가 비어 있어, 큰 이미지(ArgoCD 650 MB, notification-backend 830 MB)를 쓰는 파드는 다시 뜨기까지 3분쯤 걸린다. 그동안 replicas 1인 서비스는 503을 반환한다. 실제 503 시간은 [OKE 1.37 업그레이드와 시스템 컴포넌트 정리 기록](../incidents/2026-11-19-oke-1.37-upgrade.md)에 있다.

GARM을 사용하면 drain 전에 [확장 중단과 재개](garm.md#2-확장-중단과-재개)에 따라 신규 확장을 중단한다. 실행 중인 작업이 끝나고 잔여 러너가 없는지 확인한다.

1. `node_config_details.size`를 3으로 올리고 apply한다. 새 노드가 `Ready`이고 그 노드의 DaemonSet 파드가 모두 Running이 될 때까지 기다린다.
2. 기존 노드를 하나씩 비운다. Envoy 프록시는 PDB `minAvailable: 1`이라 하나씩만 내려간다. 노드별 분산 설정 때문에 프록시는 프록시가 없는 노드로 옮겨간다.

   ```bash
   kubectl cordon <node>
   kubectl drain <node> --ignore-daemonsets --delete-emptydir-data --timeout=15m
   ```

3. 비운 노드를 node pool에서 삭제한다. 마지막 기존 노드가 아니면 크기를 유지한 채 삭제한다. 그러면 OCI가 새 노드를 대신 만든다. 새 노드가 `Ready`가 되면 다음 노드로 넘어간다. 마지막 기존 노드는 크기를 줄이면서 삭제한다. 삭제한 뒤에 `size`만 줄이면 OCI가 지울 노드를 고르므로 새 노드가 지워질 수 있다.

   ```bash
   NP=$(terraform state show -no-color oci_containerengine_node_pool.workers | awk -F'"' '/^    id /{print $2}')
   NID=$(oci ce node-pool get --profile k8s-tf --node-pool-id "$NP" \
     --query "data.nodes[?\"private-ip\"=='<node-ip>'].id | [0]" --raw-output)
   oci ce node-pool delete-node --profile k8s-tf --node-pool-id "$NP" --node-id "$NID" \
     --is-decrement-size false --force   # 마지막 기존 노드는 true
   ```

4. `main.tf`의 `size`를 2로 되돌린다. GARM을 사용하면 새 워커의 사설 IP를 확인한다. `terraform plan`에서 `ci_garm` 송신 규칙이 현재 워커별 `/32`의 TCP `30097`만 허용하도록 바뀌는지 확인하고 적용한다. 풀의 메타데이터와 콜백 주소가 현재 워커로 연결되도록 갱신한다. [GARM 런북](garm.md#3-컨트롤러-재구성)에 따라 TLS를 확인한 뒤 [확장 중단과 재개](garm.md#2-확장-중단과-재개)에 따라 풀을 다시 연다. 마지막 plan이 `No changes`인지 확인한다. 워커 교체와 GARM 송신 규칙 갱신을 함께 수행하는 절차는 미검증이다.
5. OCI는 새 노드의 부트 볼륨을 VPU 10으로 만든다. OCI 콘솔에서 새 워커의 인스턴스를 열고 해당 인스턴스에 연결한 부트 볼륨의 OCID와 현재 VPU를 확인한다. 현재 VPU가 120이 아닌 새 부트 볼륨마다 다음 명령을 실행한다. 실행 전에 명령의 OCID를 연결 정보와 대조한다. 실행 뒤 해당 볼륨이 120 VPU인지 확인한다.

   ```bash
   oci bv boot-volume update --profile k8s-tf --boot-volume-id "<boot-volume-ocid>" --vpus-per-gb 120 --wait-for-state AVAILABLE
   ```

6. Datadog 모니터 "호스트 또는 Agent 통신 중단"과 "노드 NotReady"에서 삭제한 노드의 그룹을 Resolve한다. 삭제한 노드는 두 모니터에 Alert 그룹 또는 Warn 그룹으로 남는다.

### 5. 문서 갱신

[README 현재 구성](../../README.md#현재-구성)의 OKE 버전을 고친다. 작업 내용은 [기록 템플릿](../templates/record.md)으로 남긴다.

## 검증

```bash
kubectl get nodes -o wide
kubectl -n argocd get applications
kubectl -n envoy-gateway-system get pods -o wide -l app.kubernetes.io/component=proxy
curl -s -o /dev/null -w '%{http_code}\n' https://argocd.sqr.kr
```

- 모든 노드가 목표 버전으로 `Ready`이고 DiskPressure가 없다.
- 모든 ArgoCD 앱이 `Synced/Healthy`다.
- Envoy 프록시가 노드마다 하나씩 있고 OCI LB backend가 모두 OK다.
- `argocd.sqr.kr`과 `mllm.kr`이 정상 응답한다.

## 롤백

제어 플레인은 이전 버전으로 되돌릴 수 없다.

워커 롤백은 미검증이다. node pool은 제어 플레인과 같은 `local.kubernetes_version`을 쓴다. 그래서 워커를 되돌리려면 node pool 버전을 따로 지정한다. node pool의 `kubernetes_version`과 `oke_image_name`을 이전 값으로 돌린다. 그다음 [워커 교체](#4-워커-교체) 단계대로 노드를 다시 교체한다.

state가 어긋나면 [state 백업](#2-state-백업) 단계에서 백업한 state와 비교한다.

## 문제 해결

- node pool 변경이 `409-Conflict, Cannot update Kubernetes version which has already been set by OKE worker node image`로 실패하면 `oke_image_name`을 같은 버전의 이미지로 바꾸고 다시 plan과 apply를 실행한다. 이 오류는 버전만 바꾸고 이미지를 그대로 두면 난다. 이때 제어 플레인 업그레이드는 이미 끝난 상태다.
- `kubectl drain`이 15분 eviction timeout으로 실패하면 파드를 강제로 종료하지 않고, 새 워커와 운영 파드가 정상인지 확인한 뒤 기존 노드를 재부팅한다. 사례는 [OKE Kubernetes 업그레이드 기록](../incidents/2026-10-09-oke-upgrade.md)에 있다.
- drain 중 `external-secrets` 앱이 `Unknown`이 되면 External Secrets webhook이 Ready가 될 때까지 기다린 뒤 hard refresh한다. webhook이 다른 노드로 옮겨가는 동안 Server-Side Diff의 webhook 호출이 실패해서 생기는 상태다.

## 관련 문서

- [OKE Kubernetes 업그레이드 기록](../incidents/2026-10-09-oke-upgrade.md)
- [OKE 1.37 업그레이드와 시스템 컴포넌트 정리 기록](../incidents/2026-11-19-oke-1.37-upgrade.md)
- [OKE 버전 및 업그레이드 순서](https://docs.oracle.com/en-us/iaas/Content/ContEng/Concepts/contengupgradeoverview.htm)
- [Basic Cluster 워커 교체 절차](https://docs.oracle.com/en-us/iaas/Content/ContEng/Tasks/contengupgradingk8sworkernode_topic-Performing_an_InPlace_Worker_Node_Upgrade_by_Updating_an_Existing_Node_Pool.htm)
