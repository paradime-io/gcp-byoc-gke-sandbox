# -----------------------------------------------------------------------------
# PARADIME FORK ADDITION — do not edit upstream variables.tf.
# Nuon vars cannot express complex types, so complex inputs arrive as
# JSON-encoded strings and are jsondecode()d in-module (same node_pools_json
# pattern as the AWS sibling fork — keep the two in sync).
# -----------------------------------------------------------------------------

variable "node_pools_json" {
  type        = string
  default     = ""
  description = "JSON object of Paradime env node pools keyed by env label (pool name = label value). Each entry: {machine_type, disk_size, min_size, max_size} plus optional disk_type / node_locations. Empty string means use the built-in Paradime defaults in paradime_pools.tf. Passed as a string because Nuon [vars] cannot express complex types."

  validation {
    condition     = var.node_pools_json == "" || can(jsondecode(var.node_pools_json))
    error_message = "node_pools_json must be empty or a valid JSON object."
  }
}

variable "node_disk_size" {
  type        = number
  default     = 50
  description = "Boot disk size (GB) for the main node pool (GKE implicit default: 100). Boot disks never auto-expand; raising this applies as a rolling surge node replacement, not a pool recreate."
}
