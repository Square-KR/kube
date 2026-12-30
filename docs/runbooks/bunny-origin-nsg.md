# Bunny 원본 접근 대역 갱신

새 Envoy LB는 [Bunny CDN의 IPv4 주소](https://bunny.net/docs/cdn/ip-addresses)에서 오는 TCP 9443 연결을 원본 NSG 네 개로 받는다. Cloudflare용 기존 NSG는 TCP 80과 443을 맡는다. 원본 주소는 IPv4로 지정한다.

1. 저장소 루트에서 공식 목록을 받아 갱신한다. 스크립트는 목록에 없는 주소를 더하지 않고 인접 주소를 합치며, 남아 있는 CIDR의 그룹을 유지한다.

   ```bash
   python3 scripts/bunny-prefixes.py > terraform/bunny-origin-ipv4.json.next && \
     mv terraform/bunny-origin-ipv4.json.next terraform/bunny-origin-ipv4.json
   git diff -- terraform/bunny-origin-ipv4.json
   ```

2. 기존 OCI Object Storage backend의 state로 Terraform plan을 확인한 뒤 적용한다. [OCI 한도](https://docs.oracle.com/en-us/iaas/Content/Network/Concepts/securityrules.htm)는 LB당 NSG 다섯 개와 NSG당 규칙 120개다. 한 그룹의 기존 규칙과 새 규칙을 합친 수가 120개를 넘으면 폐기 대역의 제거를 먼저 적용한다.
3. NSG를 새로 만들 때는 아래 출력값을 [`envoy-bunny` Service](../../networking/gateway/envoy-bunny.yaml)의 `oci.oraclecloud.com/oci-network-security-groups` 어노테이션에 넣는다. CIDR만 갱신할 때는 어노테이션 변경이 필요 없다.

   ```bash
   terraform -chdir=terraform output -raw bunny_lb_nsg_ids
   ```

4. Bunny 경유 요청이 원본에 도달하는지 확인한다. 일반 인터넷에서 새 LB의 9443 포트로 보내는 직접 연결은 응답 없이 종료되어야 한다.
