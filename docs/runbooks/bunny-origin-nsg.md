# Bunny 원본 접근 대역 갱신

[`envoy-bunny` Service](../../networking/gateway/envoy-bunny.yaml)의 LB는 [Bunny CDN의 IPv4 주소](https://bunny.net/docs/cdn/ip-addresses)에서 오는 TCP 9443 연결을 원본 NSG 네 개로 받는다. Cloudflare용 NSG는 TCP 80과 443을 맡는다. LB 자체를 교체할 때는 [원본과 DNS 변경](new-cluster.md#5-원본과-dns-변경)을 따른다.

1. 저장소 루트에서 공식 목록을 받아 갱신한다. 스크립트는 목록에 없는 주소를 더하지 않고 인접 주소를 합치며, 남아 있는 CIDR의 그룹을 유지한다.

   ```bash
   python3 scripts/bunny-prefixes.py > terraform/bunny-origin-ipv4.json.next && \
     mv terraform/bunny-origin-ipv4.json.next terraform/bunny-origin-ipv4.json
   git diff -- terraform/bunny-origin-ipv4.json
   ```

2. 기존 OCI Object Storage backend의 state로 Terraform plan을 확인한 뒤 적용한다. [OCI 한도](https://docs.oracle.com/en-us/iaas/Content/Network/Concepts/securityrules.htm)는 LB당 NSG 다섯 개와 NSG당 규칙 120개다. 한 그룹의 기존 규칙과 새 규칙을 합친 수가 120개를 넘으면 폐기 대역의 제거를 먼저 적용한다.
3. Cloudflare 또는 Bunny NSG를 교체하면 `terraform output`의 `bunny_lb_nsg_ids` 값으로 [공개 Service](../../networking/gateway/envoy-bunny.yaml)의 `oci.oraclecloud.com/oci-network-security-groups` 어노테이션을 갱신한다. CIDR만 바뀌면 어노테이션을 유지한다. [EnvoyProxy](../../networking/gateway/envoy.yaml)의 내부 Service는 LB 어노테이션 없이 `ClusterIP`로 유지한다.
4. 저장소 루트에서 다음 명령으로 [Terraform 출력](../../terraform/bunny.tf)과 공개 Service의 NSG 목록을 대조한다. [불변 조건 검사](../../scripts/check-invariants.sh)는 `yq`로 Cloudflare NSG가 첫 번째인지, 이어지는 Bunny NSG 네 개가 순서대로 일치하는지 확인한다. 출력 조회나 검사가 실패하면 동기화를 중단한다.

   ```bash
   ids="$(terraform -chdir=terraform output -raw bunny_lb_nsg_ids)" &&
     BUNNY_LB_NSG_IDS="$ids" scripts/check-invariants.sh
   ```

5. Bunny 경유 요청이 원본에 도달하는지 확인한다. 일반 인터넷에서 LB의 9443 포트로 직접 연결할 수 없는지 확인한다. ArgoCD가 Cloudflare 프록시를 거쳐 응답하는지 확인한다.
