variable "ci_runner_image_id" {
  description = "Approved custom image OCID in the CI compartment. Omit to deny new launches while retaining cleanup access."
  type        = string
  default     = null

  validation {
    condition     = var.ci_runner_image_id == null || can(regex("^ocid1[.]image[.]oc1[.]ap-seoul-1[.][a-z0-9]+$", var.ci_runner_image_id))
    error_message = "ci_runner_image_id must be a Seoul image OCID."
  }
}

resource "oci_identity_compartment" "ci" {
  compartment_id = var.compartment_id
  name           = "squarek8s-ci"
  description    = "Ephemeral GARM runners and approved runner images"
  freeform_tags  = local.tags
}

resource "oci_identity_group" "ci" {
  compartment_id = var.compartment_id
  name           = "squarek8s-ci-controllers"
  description    = "GARM controllers for the CI compartment"
  freeform_tags  = local.tags
}

resource "oci_identity_user" "ci" {
  compartment_id = var.compartment_id
  name           = "squarek8s-garm"
  description    = "GARM OCI provider"
  freeform_tags  = local.tags
}

resource "oci_identity_user_capabilities_management" "ci" {
  user_id                      = oci_identity_user.ci.id
  can_use_api_keys             = true
  can_use_auth_tokens          = false
  can_use_console_password     = false
  can_use_customer_secret_keys = false
  can_use_smtp_credentials     = false
}

resource "oci_identity_user_group_membership" "ci" {
  group_id = oci_identity_group.ci.id
  user_id  = oci_identity_user.ci.id
}

locals {
  ci_principal = "Allow group id ${oci_identity_group.ci.id} to"
  ci_scope     = "in compartment id ${oci_identity_compartment.ci.id}"
}

resource "oci_identity_policy" "ci" {
  compartment_id = oci_identity_compartment.ci.id
  name           = "squarek8s-garm"
  description    = "List, launch and terminate isolated GARM runners"
  freeform_tags  = local.tags

  # 이미지 승인 전이나 신규 생성 중단 시에도 기존 러너는 조회하고 종료할 수 있어야 한다.
  statements = concat(
    [
      "${local.ci_principal} {INSTANCE_READ} ${local.ci_scope} where any {request.operation = 'ListInstances', request.operation = 'GetInstance'}",
      "${local.ci_principal} {INSTANCE_DELETE, VNIC_DELETE, SUBNET_DETACH, VOLUME_ATTACHMENT_DELETE, VOLUME_WRITE, INSTANCE_DETACH_VOLUME} ${local.ci_scope} where request.operation = 'TerminateInstance'",
    ],
    var.ci_runner_image_id == null ? [] : [
      "${local.ci_principal} {INSTANCE_CREATE, VNIC_CREATE, VNIC_ATTACH, SUBNET_ATTACH, NETWORK_SECURITY_GROUP_UPDATE_MEMBERS, VNIC_ASSOCIATE_NETWORK_SECURITY_GROUP} ${local.ci_scope} where request.operation = 'LaunchInstance'",
      "${local.ci_principal} {INSTANCE_READ, INSTANCE_IMAGE_INSPECT, VNIC_READ, SUBNET_READ, NETWORK_SECURITY_GROUP_READ, PRIVATE_IP_READ, VOLUME_READ, VOLUME_ATTACHMENT_READ} ${local.ci_scope}",
      "${local.ci_principal} {INSTANCE_IMAGE_READ} ${local.ci_scope} where target.image.id = '${var.ci_runner_image_id}'",
    ],
  )
}

output "ci_runner" {
  description = "GARM provider identifiers. Register its public API key separately."
  value = {
    compartment_id            = oci_identity_compartment.ci.id
    subnet_id                 = oci_core_subnet.ci.id
    network_security_group_id = oci_core_network_security_group.ci.id
    user_id                   = oci_identity_user.ci.id
  }
}
