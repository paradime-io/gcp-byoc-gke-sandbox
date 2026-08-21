# -----------------------------------------------------------------------------
# PARADIME FORK ADDITION — Paradime env node pools.
#
# The Paradime app charts HARDCODE node affinities on the `env` label
# (env=worker-arm / cronjobs-arm / theia-arm / scheduler-arm) with matching
# env=<value>:NoSchedule taints, and every Paradime image is arm64-only. This
# file provisions one Arm node pool per env value so those charts can schedule.
# The topology mirrors the AWS sandbox's `node_pools_json` (single-tenant
# sizing: SaaS parity is topology, not capacity).
#
# Facts verified by hand on a live GKE Standard install (europe-west2):
#
#   1. The only Arm machine series available in europe-west2 is C4A (Axion).
#   2. C4A machines CANNOT use pd-* disks — boot disks must be
#      hyperdisk-balanced. A pool with the (implicit) pd-balanced default
#      fails to create.
#   3. GKE force-adds the taint kubernetes.io/arch=arm64:NoSchedule to Arm
#      node pools even when custom taints are specified. The app charts carry
#      a toleration for it. With google provider >= 5.0 the `taint` attribute
#      only tracks config-declared taints (API-added ones surface in
#      `effective_taints`), so this causes no perpetual diff.
#   4. The cronjobs pool went CPU-full at a single node — the autoscaling
#      ranges below are required, not decorative.
#
# The upstream DEFAULT pool ("main", x86) is deliberately untouched: it hosts
# the multi-arch platform charts.
#
# Like the upstream main pool, these pools are regional (location =
# var.region, no node_locations pinning), so autoscaling counts are PER ZONE.
# A per-pool optional `node_locations` key can pin zones if a machine series
# is not available in every zone of the region.
# -----------------------------------------------------------------------------

locals {
  # Built-in defaults, used when var.node_pools_json is empty. Key = env label
  # value = node pool name.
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

  # See paradime_variables.tf for why this arrives as a JSON string. Both
  # conditional arms must be strings (decoded once, after selection):
  # Terraform's conditional requires unifiable types, and an override object
  # whose entries omit optional keys cannot unify with the fully-populated
  # default object.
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

  # Optional per-pool zone pinning (list of zones); null inherits the
  # cluster's zones, matching the upstream main pool.
  # SINGLE ZONE by default, not the cluster's three (proven on byoc-gcp-dev-2,
  # 2026-08-21): a regional C4A pool flaps to RUNNING_WITH_ERROR when one
  # zone's Arm bring-up lags, terraform taints it, and every retry recreates
  # into the same race — and regional min counts are PER ZONE, tripling the
  # sandbox's idle Arm footprint. A per-pool node_locations key still
  # overrides for multi-zone pools.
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

    # Verified fact 2: C4A rejects pd-* boot disks.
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

    # Matching containment taint: only workloads that both select the label
    # and tolerate the taint land here. GKE additionally force-adds
    # kubernetes.io/arch=arm64:NoSchedule (verified fact 3).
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
