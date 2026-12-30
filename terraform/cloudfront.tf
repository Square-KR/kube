locals {
  cloudfront_origin_ipv4 = toset(jsondecode(file("${path.module}/cloudfront-origin-ipv4.json")))
}

resource "oci_core_network_security_group" "cloudfront" {
  compartment_id = var.compartment_id
  vcn_id         = oci_core_vcn.main.id
  display_name   = "squarek8s-cloudfront-origin-nsg"
  freeform_tags  = local.tags

  lifecycle {
    precondition {
      condition = length(local.cloudfront_origin_ipv4) > 0 && length(local.cloudfront_origin_ipv4) <= 120 && alltrue([
        for cidr in local.cloudfront_origin_ipv4 : can(cidrnetmask(cidr)) && !endswith(cidr, "/0")
      ])
      error_message = "CloudFront 원본 IPv4 대역이 비었거나 잘못됐거나 NSG 한도를 넘었습니다."
    }
  }
}

resource "oci_core_network_security_group_security_rule" "cloudfront_https" {
  for_each                  = local.cloudfront_origin_ipv4
  network_security_group_id = oci_core_network_security_group.cloudfront.id
  direction                 = "INGRESS"
  protocol                  = "6"
  source                    = each.key
  source_type               = "CIDR_BLOCK"
  stateless                 = false
  description               = "CloudFront origin HTTPS"

  tcp_options {
    destination_port_range {
      min = 8443
      max = 8443
    }
  }
}

output "cloudfront_nsg_id" {
  value = oci_core_network_security_group.cloudfront.id
}
