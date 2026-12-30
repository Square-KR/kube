locals {
  bunny_nsg_groups   = toset(["1", "2", "3", "4"])
  bunny_origin_ipv4  = jsondecode(file("${path.module}/bunny-origin-ipv4.json"))
  bunny_origin_cidrs = flatten(values(local.bunny_origin_ipv4))
  bunny_origin_rules = merge([
    for group, cidrs in local.bunny_origin_ipv4 : {
      for cidr in cidrs : "${group}:${cidr}" => { group = group, cidr = cidr }
    }
  ]...)
}

resource "oci_core_network_security_group" "bunny" {
  for_each       = local.bunny_nsg_groups
  compartment_id = var.compartment_id
  vcn_id         = oci_core_vcn.main.id
  display_name   = "squarek8s-bunny-origin-nsg-${each.key}"
  freeform_tags  = local.tags

  lifecycle {
    precondition {
      condition = alltrue([
        toset(keys(local.bunny_origin_ipv4)) == local.bunny_nsg_groups,
        length(local.bunny_origin_cidrs) > 0,
        length(distinct(local.bunny_origin_cidrs)) == length(local.bunny_origin_cidrs),
        length(try(local.bunny_origin_ipv4[each.key], [])) <= 120,
        alltrue([
          for cidr in try(local.bunny_origin_ipv4[each.key], []) : can(cidrnetmask(cidr)) && can(regex("/([1-9]|[12][0-9]|3[0-2])$", cidr))
        ]),
      ])
      error_message = "Bunny 원본 IPv4 목록의 그룹, 중복 대역, CIDR 형식 및 NSG 한도를 확인하세요."
    }
  }
}

resource "oci_core_network_security_group_security_rule" "bunny_https" {
  for_each                  = local.bunny_origin_rules
  network_security_group_id = oci_core_network_security_group.bunny[each.value.group].id
  direction                 = "INGRESS"
  protocol                  = "6"
  source                    = each.value.cidr
  source_type               = "CIDR_BLOCK"
  stateless                 = false
  description               = "Bunny origin HTTPS"

  tcp_options {
    destination_port_range {
      min = 9443
      max = 9443
    }
  }
}

output "bunny_lb_nsg_ids" {
  value = join(",", concat([oci_core_network_security_group.envoy_lb.id], [
    for group in sort(keys(oci_core_network_security_group.bunny)) : oci_core_network_security_group.bunny[group].id
  ]))
}
