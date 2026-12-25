locals {
  region             = "ap-seoul-1"
  vcn_cidr           = "10.20.0.0/16"
  public_subnet_cidr = "10.20.0.0/24"
  worker_subnet_cidr = "10.20.1.0/24"
  pod_cidr           = "10.244.0.0/16"
  service_cidr       = "10.96.0.0/16"
  kubernetes_version = "v1.37.1"
  oke_image_name     = "Oracle-Linux-9.8-aarch64-2026.10.16-0-OKE-1.37.1-2067"
  shape              = "VM.Standard.A1.Flex"

  cloudflare_ipv4_cidrs = toset([
    "103.21.244.0/22",
    "103.22.200.0/22",
    "103.31.4.0/22",
    "104.16.0.0/13",
    "104.24.0.0/14",
    "108.162.192.0/18",
    "131.0.72.0/22",
    "141.101.64.0/18",
    "162.158.0.0/15",
    "172.64.0.0/13",
    "173.245.48.0/20",
    "188.114.96.0/20",
    "190.93.240.0/20",
    "197.234.240.0/22",
    "198.41.128.0/17",
  ])
  envoy_lb_ingress_rules = {
    for rule in setproduct(local.cloudflare_ipv4_cidrs, toset([80, 443])) :
    "${replace(rule[0], "/", "-")}-${rule[1]}" => {
      source = rule[0]
      port   = rule[1]
    }
  }

  availability_domain = data.oci_identity_availability_domains.available.availability_domains[0].name
  oke_image_id = one([
    for source in data.oci_containerengine_node_pool_option.available.sources : source.image_id
    if source.source_name == local.oke_image_name
  ])
  tags = {
    "managed-by" = "terraform"
    project      = "squarek8s"
  }
}

data "oci_identity_availability_domains" "available" {
  compartment_id = var.compartment_id
}

data "oci_identity_fault_domains" "available" {
  availability_domain = local.availability_domain
  compartment_id      = var.compartment_id
}

data "oci_core_services" "available" {}

data "oci_core_images" "bastion" {
  compartment_id           = var.compartment_id
  operating_system         = "Canonical Ubuntu"
  operating_system_version = "24.04"
  shape                    = local.shape
  sort_by                  = "TIMECREATED"
  sort_order               = "DESC"
}

data "oci_containerengine_node_pool_option" "available" {
  compartment_id      = var.compartment_id
  node_pool_option_id = "all"
}

resource "oci_core_vcn" "main" {
  cidr_blocks    = [local.vcn_cidr]
  compartment_id = var.compartment_id
  display_name   = "squarek8s-vcn"
  dns_label      = "squarek8s"
  freeform_tags  = local.tags
}

resource "oci_core_internet_gateway" "main" {
  compartment_id = var.compartment_id
  display_name   = "squarek8s-internet-gateway"
  enabled        = true
  freeform_tags  = local.tags
  vcn_id         = oci_core_vcn.main.id
}

resource "oci_core_nat_gateway" "main" {
  compartment_id = var.compartment_id
  display_name   = "squarek8s-nat-gateway"
  freeform_tags  = local.tags
  vcn_id         = oci_core_vcn.main.id
}

resource "oci_core_service_gateway" "main" {
  compartment_id = var.compartment_id
  display_name   = "squarek8s-service-gateway"
  freeform_tags  = local.tags
  vcn_id         = oci_core_vcn.main.id

  services {
    service_id = data.oci_core_services.available.services[0].id
  }
}

resource "oci_core_route_table" "public" {
  compartment_id = var.compartment_id
  display_name   = "squarek8s-public-routes"
  freeform_tags  = local.tags
  vcn_id         = oci_core_vcn.main.id

  route_rules {
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
    network_entity_id = oci_core_internet_gateway.main.id
  }
}

resource "oci_core_route_table" "private" {
  compartment_id = var.compartment_id
  display_name   = "squarek8s-private-routes"
  freeform_tags  = local.tags
  vcn_id         = oci_core_vcn.main.id

  route_rules {
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
    network_entity_id = oci_core_nat_gateway.main.id
  }

  route_rules {
    destination       = data.oci_core_services.available.services[0].cidr_block
    destination_type  = "SERVICE_CIDR_BLOCK"
    network_entity_id = oci_core_service_gateway.main.id
  }
}

resource "oci_core_security_list" "public" {
  compartment_id = var.compartment_id
  display_name   = "squarek8s-public-security-list"
  freeform_tags  = local.tags
  vcn_id         = oci_core_vcn.main.id

  egress_security_rules {
    destination = "0.0.0.0/0"
    protocol    = "all"
  }

  ingress_security_rules {
    protocol = "all"
    source   = local.vcn_cidr
  }

  dynamic "ingress_security_rules" {
    for_each = toset([22, 6443])
    content {
      protocol = "6"
      source   = var.admin_cidr
      tcp_options {
        min = ingress_security_rules.value
        max = ingress_security_rules.value
      }
    }
  }

  # Envoy Service를 security-rule-management-mode None으로 바꾸기 전에 OCI Cloud Controller가 추가한 NodePort 규칙이 남아 있다.
  # VCN 전체 허용 규칙과 겹쳐 영향은 없으며, 정리할 때까지 Terraform이 이 차이를 되돌리지 않게 한다.
  lifecycle {
    ignore_changes = [egress_security_rules]
  }
}

resource "oci_core_network_security_group" "envoy_lb" {
  compartment_id = var.compartment_id
  display_name   = "squarek8s-envoy-lb-nsg"
  freeform_tags  = local.tags
  vcn_id         = oci_core_vcn.main.id
}

resource "oci_core_network_security_group_security_rule" "envoy_lb_ingress" {
  for_each = local.envoy_lb_ingress_rules

  description               = "Allow Cloudflare proxy traffic"
  direction                 = "INGRESS"
  network_security_group_id = oci_core_network_security_group.envoy_lb.id
  protocol                  = "6"
  source                    = each.value.source
  source_type               = "CIDR_BLOCK"
  stateless                 = false

  tcp_options {
    destination_port_range {
      min = each.value.port
      max = each.value.port
    }
  }
}

resource "oci_core_security_list" "workers" {
  compartment_id = var.compartment_id
  display_name   = "squarek8s-worker-security-list"
  freeform_tags  = local.tags
  vcn_id         = oci_core_vcn.main.id

  egress_security_rules {
    destination = "0.0.0.0/0"
    protocol    = "all"
  }

  ingress_security_rules {
    protocol = "all"
    source   = local.vcn_cidr
  }

  # Envoy Service를 security-rule-management-mode None으로 바꾸기 전에 OCI Cloud Controller가 추가한 NodePort 규칙이 남아 있다.
  # VCN 전체 허용 규칙과 겹쳐 영향은 없으며, 정리할 때까지 Terraform이 이 차이를 되돌리지 않게 한다.
  lifecycle {
    ignore_changes = [ingress_security_rules]
  }
}

resource "oci_core_subnet" "public" {
  cidr_block                 = local.public_subnet_cidr
  compartment_id             = var.compartment_id
  display_name               = "squarek8s-public-subnet"
  dns_label                  = "public"
  freeform_tags              = local.tags
  prohibit_public_ip_on_vnic = false
  route_table_id             = oci_core_route_table.public.id
  security_list_ids          = [oci_core_security_list.public.id]
  vcn_id                     = oci_core_vcn.main.id
}

resource "oci_core_subnet" "workers" {
  cidr_block                 = local.worker_subnet_cidr
  compartment_id             = var.compartment_id
  display_name               = "squarek8s-worker-subnet"
  dns_label                  = "workers"
  freeform_tags              = local.tags
  prohibit_public_ip_on_vnic = true
  route_table_id             = oci_core_route_table.private.id
  security_list_ids          = [oci_core_security_list.workers.id]
  vcn_id                     = oci_core_vcn.main.id
}

resource "oci_containerengine_cluster" "main" {
  compartment_id     = var.compartment_id
  kubernetes_version = local.kubernetes_version
  name               = "squarek8s"
  type               = "BASIC_CLUSTER"
  vcn_id             = oci_core_vcn.main.id
  freeform_tags      = local.tags

  cluster_pod_network_options {
    cni_type = "FLANNEL_OVERLAY"
  }

  endpoint_config {
    is_public_ip_enabled = true
    subnet_id            = oci_core_subnet.public.id
  }

  options {
    add_ons {
      is_kubernetes_dashboard_enabled = false
      is_tiller_enabled               = false
    }

    kubernetes_network_config {
      pods_cidr     = local.pod_cidr
      services_cidr = local.service_cidr
    }

    service_lb_subnet_ids = [oci_core_subnet.public.id]
  }
}

resource "oci_containerengine_node_pool" "workers" {
  cluster_id         = oci_containerengine_cluster.main.id
  compartment_id     = var.compartment_id
  kubernetes_version = local.kubernetes_version
  name               = "squarek8s-workers"
  node_shape         = local.shape
  freeform_tags      = local.tags
  ssh_public_key     = file(pathexpand(var.ssh_public_key_path))

  node_metadata = {
    user_data = base64encode(file("${path.module}/worker-init.sh"))
  }

  initial_node_labels {
    key   = "node-role"
    value = "worker"
  }

  node_config_details {
    size = 2

    placement_configs {
      availability_domain = local.availability_domain
      fault_domains       = data.oci_identity_fault_domains.available.fault_domains[*].name
      subnet_id           = oci_core_subnet.workers.id
    }
  }

  node_shape_config {
    memory_in_gbs = 8
    ocpus         = 1
  }

  node_source_details {
    boot_volume_size_in_gbs = 50
    image_id                = local.oke_image_id
    source_type             = "IMAGE"
  }
}

resource "oci_core_instance" "bastion" {
  availability_domain  = local.availability_domain
  compartment_id       = var.compartment_id
  display_name         = "squarek8s-bastion-db"
  fault_domain         = data.oci_identity_fault_domains.available.fault_domains[0].name
  freeform_tags        = local.tags
  preserve_boot_volume = false
  shape                = local.shape

  shape_config {
    memory_in_gbs = 8
    ocpus         = 2
  }

  create_vnic_details {
    assign_public_ip = true
    display_name     = "squarek8s-bastion-db"
    hostname_label   = "bastion-db"
    private_ip       = "10.20.0.45"
    subnet_id        = oci_core_subnet.public.id
  }

  metadata = {
    ssh_authorized_keys = file(pathexpand(var.ssh_public_key_path))
  }

  # 부트 볼륨 VPU는 OCI CLI로 관리한다. boot_volume_vpus_per_gb를 바꾸면 인스턴스가 교체된다.
  source_details {
    boot_volume_size_in_gbs = 50
    source_id               = data.oci_core_images.bastion.images[0].id
    source_type             = "image"
  }

  # 최신 이미지로 바뀐 source_id를 apply하면 부트 볼륨이 교체되어 PostgreSQL과 Tailscale 설치가 사라진다.
  lifecycle {
    ignore_changes = [source_details[0].source_id]
  }
}

resource "oci_core_volume" "postgres" {
  availability_domain = local.availability_domain
  compartment_id      = var.compartment_id
  display_name        = "squarek8s-postgres-data"
  freeform_tags       = local.tags
  size_in_gbs         = 50
  vpus_per_gb         = 120

  # 이 볼륨을 지우면 모든 서비스 DB의 운영 데이터가 사라진다. 해제 조건은 docs/runbooks/new-cluster.md에 있다.
  lifecycle {
    prevent_destroy = true
  }
}

resource "oci_core_volume_attachment" "postgres" {
  attachment_type = "paravirtualized"
  instance_id     = oci_core_instance.bastion.id
  is_read_only    = false
  is_shareable    = false
  volume_id       = oci_core_volume.postgres.id
}

# 매일 03:00 KST 증분 백업을 7일, 일요일 백업을 4주 보존한다.
resource "oci_core_volume_backup_policy" "postgres" {
  compartment_id = var.compartment_id
  display_name   = "squarek8s-postgres-backup"
  freeform_tags  = local.tags

  schedules {
    backup_type       = "INCREMENTAL"
    period            = "ONE_DAY"
    offset_type       = "STRUCTURED"
    hour_of_day       = 18
    time_zone         = "UTC"
    retention_seconds = 7 * 24 * 60 * 60
  }

  schedules {
    backup_type       = "INCREMENTAL"
    period            = "ONE_WEEK"
    offset_type       = "STRUCTURED"
    day_of_week       = "SATURDAY"
    hour_of_day       = 18
    time_zone         = "UTC"
    retention_seconds = 28 * 24 * 60 * 60
  }
}

resource "oci_core_volume_backup_policy_assignment" "postgres" {
  asset_id  = oci_core_volume.postgres.id
  policy_id = oci_core_volume_backup_policy.postgres.id
}
