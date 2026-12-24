locals {
  # VCN 내부 경로는 NAT를 거치지 않는다. 사설망, CGNAT, 루프백, 링크 로컬, 224.0.0.0/3을 뺀다.
  ci_https_cidrs = toset([
    "1.0.0.0/8", "2.0.0.0/7", "4.0.0.0/6", "8.0.0.0/7", "11.0.0.0/8", "12.0.0.0/6",
    "16.0.0.0/4", "32.0.0.0/3", "64.0.0.0/3", "96.0.0.0/6", "100.0.0.0/10", "100.128.0.0/9",
    "101.0.0.0/8", "102.0.0.0/7", "104.0.0.0/5", "112.0.0.0/5", "120.0.0.0/6", "124.0.0.0/7",
    "126.0.0.0/8", "128.0.0.0/3", "160.0.0.0/5", "168.0.0.0/8", "169.0.0.0/9", "169.128.0.0/10",
    "169.192.0.0/11", "169.224.0.0/12", "169.240.0.0/13", "169.248.0.0/14", "169.252.0.0/15",
    "169.255.0.0/16", "170.0.0.0/7", "172.0.0.0/12", "172.32.0.0/11", "172.64.0.0/10",
    "172.128.0.0/9", "173.0.0.0/8", "174.0.0.0/7", "176.0.0.0/4", "192.0.0.0/9",
    "192.128.0.0/11", "192.160.0.0/13", "192.169.0.0/16", "192.170.0.0/15", "192.172.0.0/14",
    "192.176.0.0/12", "192.192.0.0/10", "193.0.0.0/8", "194.0.0.0/7", "196.0.0.0/6",
    "200.0.0.0/5", "208.0.0.0/4",
  ])
}

resource "oci_core_route_table" "ci" {
  compartment_id = oci_identity_compartment.ci.id
  display_name   = "squarek8s-ci-routes"
  freeform_tags  = local.tags
  vcn_id         = oci_core_vcn.main.id

  route_rules {
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
    network_entity_id = oci_core_nat_gateway.main.id
  }
}

# 보안 목록과 NSG의 허용 규칙은 합쳐지므로 기본 목록 대신 빈 목록을 연결한다.
resource "oci_core_security_list" "ci" {
  compartment_id = oci_identity_compartment.ci.id
  display_name   = "squarek8s-ci-empty"
  freeform_tags  = local.tags
  vcn_id         = oci_core_vcn.main.id
}

resource "oci_core_subnet" "ci" {
  cidr_block                 = cidrsubnet(local.vcn_cidr, 8, 2)
  compartment_id             = oci_identity_compartment.ci.id
  display_name               = "squarek8s-ci-subnet"
  dns_label                  = "ci"
  freeform_tags              = local.tags
  prohibit_public_ip_on_vnic = true
  route_table_id             = oci_core_route_table.ci.id
  security_list_ids          = [oci_core_security_list.ci.id]
  vcn_id                     = oci_core_vcn.main.id
}

resource "oci_core_network_security_group" "ci" {
  compartment_id = oci_identity_compartment.ci.id
  display_name   = "squarek8s-ci-nsg"
  freeform_tags  = local.tags
  vcn_id         = oci_core_vcn.main.id
}

# OCI의 링크 로컬 트래픽은 NSG를 우회하므로 IMDS 접근은 이미지에서 따로 제한한다.
resource "oci_core_network_security_group_security_rule" "ci_https" {
  for_each = local.ci_https_cidrs

  network_security_group_id = oci_core_network_security_group.ci.id
  direction                 = "EGRESS"
  destination               = each.value
  destination_type          = "CIDR_BLOCK"
  protocol                  = "6"
  stateless                 = false

  tcp_options {
    destination_port_range {
      min = 443
      max = 443
    }
  }
}

variable "ci_garm_enabled" {
  description = "Allow CI runners to reach the GARM proxy after the worker pool is ready."
  type        = bool
  default     = false
}

# 외부 트래픽의 출발지 주소를 보존하는 GARM NodePort로만 연결한다.
resource "oci_core_network_security_group_security_rule" "ci_garm" {
  for_each = var.ci_garm_enabled ? toset([for node in oci_containerengine_node_pool.workers.nodes : node.private_ip if node.state == "ACTIVE"]) : toset([])

  network_security_group_id = oci_core_network_security_group.ci.id
  direction                 = "EGRESS"
  destination               = "${each.value}/32"
  destination_type          = "CIDR_BLOCK"
  protocol                  = "6"
  stateless                 = false

  tcp_options {
    destination_port_range {
      min = 30097
      max = 30097
    }
  }
}
