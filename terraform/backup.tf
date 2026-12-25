resource "oci_identity_dynamic_group" "postgres_host" {
  compartment_id = var.compartment_id
  name           = "squarek8s-postgres-host"
  description    = "PostgreSQL host reporting and uploading its backups"
  matching_rule  = "instance.id = '${oci_core_instance.bastion.id}'"
  freeform_tags  = local.tags
}

data "oci_objectstorage_namespace" "current" {
  compartment_id = var.compartment_id
}

locals {
  postgres_dump_bucket = "squarek8s-postgres-dumps"
}

# ListVolumeBackups는 백업과 볼륨의 inspect 권한을 모두 요구한다.
# 호스트가 침해돼도 기존 덤프를 읽거나 덮어쓰거나 지우지 못하도록 OBJECT_CREATE만 준다.
resource "oci_identity_policy" "postgres_host" {
  compartment_id = var.compartment_id
  name           = "squarek8s-postgres-host"
  description    = "List volume backups and upload new database dumps"
  freeform_tags  = local.tags
  statements = concat(
    [
      for kind in ["volume-backups", "volumes"] :
      "Allow dynamic-group id ${oci_identity_dynamic_group.postgres_host.id} to inspect ${kind} in compartment id ${var.compartment_id} where request.operation = 'ListVolumeBackups'"
    ],
    ["Allow dynamic-group id ${oci_identity_dynamic_group.postgres_host.id} to {OBJECT_CREATE} in compartment id ${var.compartment_id} where target.bucket.name = '${local.postgres_dump_bucket}'"],
  )
}

resource "oci_objectstorage_bucket" "postgres_dumps" {
  compartment_id = var.compartment_id
  namespace      = data.oci_objectstorage_namespace.current.namespace
  name           = local.postgres_dump_bucket
  access_type    = "NoPublicAccess"
  freeform_tags  = local.tags
}

# 수명 주기 규칙은 Object Storage 서비스의 권한으로 객체를 지운다.
resource "oci_identity_policy" "postgres_dump_expiry" {
  compartment_id = var.compartment_id
  name           = "squarek8s-postgres-dump-expiry"
  description    = "Let Object Storage delete expired database dumps"
  freeform_tags  = local.tags
  statements = [
    "Allow service objectstorage-${local.region} to {BUCKET_INSPECT, BUCKET_READ, OBJECT_INSPECT, OBJECT_DELETE} in compartment id ${var.compartment_id} where target.bucket.name = '${local.postgres_dump_bucket}'",
  ]
}

resource "oci_objectstorage_object_lifecycle_policy" "postgres_dumps" {
  namespace = oci_objectstorage_bucket.postgres_dumps.namespace
  bucket    = oci_objectstorage_bucket.postgres_dumps.name

  rules {
    name        = "expire-dumps"
    action      = "DELETE"
    is_enabled  = true
    time_amount = 30
    time_unit   = "DAYS"
  }

  depends_on = [oci_identity_policy.postgres_dump_expiry]
}
