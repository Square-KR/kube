resource "oci_identity_dynamic_group" "postgres_host" {
  compartment_id = var.compartment_id
  name           = "squarek8s-postgres-host"
  description    = "PostgreSQL host reading its own backup state"
  matching_rule  = "instance.id = '${oci_core_instance.bastion.id}'"
  freeform_tags  = local.tags
}

# ListVolumeBackups는 백업과 볼륨의 inspect 권한을 모두 요구한다.
resource "oci_identity_policy" "postgres_host" {
  compartment_id = var.compartment_id
  name           = "squarek8s-postgres-host"
  description    = "List volume backups to report their age"
  freeform_tags  = local.tags
  statements = [
    for kind in ["volume-backups", "volumes"] :
    "Allow dynamic-group id ${oci_identity_dynamic_group.postgres_host.id} to inspect ${kind} in compartment id ${var.compartment_id} where request.operation = 'ListVolumeBackups'"
  ]
}
