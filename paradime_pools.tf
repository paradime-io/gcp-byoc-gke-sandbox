# -----------------------------------------------------------------------------
# PARADIME FORK ADDITION — one Arm node pool per Paradime env label
# (worker-arm / cronjobs-arm / theia-arm / scheduler-arm). The app charts
# select on the env label + matching taint, and all Paradime images are
# arm64-only. The upstream "main" pool (x86, platform charts) is deliberately
# untouched. Constraints:
# - C4A is the only Arm machine series available in europe-west2.
# - C4A cannot use pd-* boot disks; hyperdisk-balanced is required.
# - GKE force-adds kubernetes.io/arch=arm64:NoSchedule even with custom
#   taints; provider >= 5.0 tracks only config-declared taints, so no
#   perpetual diff.
# - Regional pools' autoscaling min counts are PER ZONE.
# -----------------------------------------------------------------------------

locals {
  # Built-in defaults when var.node_pools_json is empty. Key = env label =
  # pool name.
  paradime_default_node_pools = {
    "worker-arm" = {
      machine_type = "c4a-standard-4"
      disk_size    = 50
      min_size     = 1
      max_size     = 4
    }
    "cronjobs-arm" = {
      machine_type = "c4a-standard-2"
      disk_size    = 25
      min_size     = 1
      max_size     = 3
    }
    "theia-arm" = {
      machine_type = "c4a-standard-2"
      disk_size    = 50
      min_size     = 1
      max_size     = 4
    }
    "scheduler-arm" = {
      machine_type = "c4a-standard-1"
      disk_size    = 75
      min_size     = 1
      max_size     = 3
    }
  }

  # JSON string because Nuon vars cannot express complex types (see
  # paradime_variables.tf). Both conditional arms must be strings — an
  # override object with omitted optional keys cannot type-unify with the
  # full default object, so decode once after selection.
  paradime_node_pools = jsondecode(
    var.node_pools_json != "" ? var.node_pools_json : jsonencode(local.paradime_default_node_pools)
  )
}

# One node pool per env label. Every optional key falls back to a sane
# default so an override entry can be as small as {}.
resource "google_container_node_pool" "paradime" {
  for_each = local.paradime_node_pools

  project  = var.project_id
  name     = each.key
  cluster  = google_container_cluster.autopilot.name
  location = var.region

  # Single zone by default: regional min counts are PER ZONE, and a regional
  # C4A pool flaps RUNNING_WITH_ERROR when one zone's Arm bring-up lags.
  # A per-pool node_locations key overrides for multi-zone pools.
  node_locations = try(each.value.node_locations, ["${var.region}-a"])

  initial_node_count = try(each.value.min_size, 1)

  autoscaling {
    min_node_count  = try(each.value.min_size, 1)
    max_node_count  = try(each.value.max_size, 4)
    location_policy = "BALANCED"
  }

  management {
    auto_repair  = true
    auto_upgrade = true
  }

  node_config {
    machine_type    = try(each.value.machine_type, "c4a-standard-2")
    service_account = var.gke_node_pool_sa_email

    # C4A rejects pd-* boot disks; hyperdisk-balanced is required.
    disk_type    = try(each.value.disk_type, "hyperdisk-balanced")
    disk_size_gb = try(each.value.disk_size, 50)

    # Required for Workload Identity (matches upstream main pool).
    workload_metadata_config {
      mode = "GKE_METADATA"
    }

    shielded_instance_config {
      enable_secure_boot          = var.node_secure_boot
      enable_integrity_monitoring = true
    }

    oauth_scopes = [
      "https://www.googleapis.com/auth/cloud-platform",
    ]

    # The env label is what the app charts' node affinities select on.
    labels = merge(local.default_labels, { env = each.key })

    # Paired with the env label above: only workloads selecting the label and
    # tolerating the taint land here. GKE additionally force-adds
    # kubernetes.io/arch=arm64:NoSchedule.
    taint {
      key    = "env"
      value  = each.key
      effect = "NO_SCHEDULE"
    }
  }

  lifecycle {
    # initial_node_count is create-time only; a later min_size change must
    # not force pool replacement.
    ignore_changes = [initial_node_count]
  }
}
