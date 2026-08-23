# -----------------------------------------------------------------------------
# PARADIME FORK ADDITION — do not edit upstream variables.tf.
#
# Nuon delivers every sandbox variable as a STRING through tfvars, so complex
# inputs cannot be expressed as native Terraform maps/objects. Complex values
# therefore arrive as a JSON-encoded string and are jsondecode()d inside the
# module. The AWS sibling fork (paradime-io/aws-byoc-eks-sandbox) uses the
# same `node_pools_json` pattern for the same reason — keep the two in sync.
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
  description = "Boot disk size (GB) for the main node pool. GKE's implicit default is 100 GB; 50 GB is a safe floor for the main pool's platform/system pods (~15-25 GB steady state — image-heavy workloads live on the Arm pools, sized in paradime_pools.tf). Raising this later is a one-line change applied as a rolling node replacement (surge upgrade), not a pool recreate; boot disks are stateless so nothing is lost."
}
