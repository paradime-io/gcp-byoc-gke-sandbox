# Paradime fork notes (`paradime-io/gcp-byoc-gke-sandbox`)

This repo is Paradime's fork of [`nuonco/gcp-gke-sandbox`](https://github.com/nuonco/gcp-gke-sandbox).
It is the **golden source** for Paradime GCP BYOC installs: we maintain it and
periodically merge **from** upstream. To keep those merges cheap, fork changes
are **additive and contained** — new `paradime_*.tf` files and this document,
never edits to upstream files unless unavoidable.

## What the fork adds

| File | Purpose |
|------|---------|
| `paradime_pools.tf` | The four Paradime env node pools (`worker-arm`, `cronjobs-arm`, `theia-arm`, `scheduler-arm`): C4A (Axion) Arm machines, `hyperdisk-balanced` boot disks, `env=<name>` label + `env=<name>:NO_SCHEDULE` taint, autoscaling. The app charts hardcode affinities/tolerations on exactly these label/taint pairs, and every Paradime image is arm64-only. The upstream `main` pool stays x86 and untouched — it hosts the multi-arch platform charts. |
| `paradime_variables.tf` | `node_pools_json` — a **string** variable holding a JSON object of pool overrides, decoded with `jsondecode()`. Nuon delivers every sandbox var as a string through tfvars, so complex inputs cannot be native maps. Empty string = built-in defaults. Mirrors the same-named variable in `paradime-io/aws-byoc-eks-sandbox`. |
| `README-PARADIME.md` | This file. |

Verified on a live install (europe-west2, GKE Standard) and recorded in
`paradime_pools.tf`: C4A is the only Arm series in europe-west2; C4A cannot
use `pd-*` disks (hyperdisk-balanced required); GKE force-adds
`kubernetes.io/arch=arm64:NoSchedule` to Arm pools (charts tolerate it); the
cronjobs pool goes CPU-full at one node, so the autoscaling ranges are
load-bearing.

### `node_pools_json` shape

```json
{
  "worker-arm":    {"machine_type": "c4a-standard-4", "disk_size": 50, "min_size": 1, "max_size": 4},
  "cronjobs-arm":  {"machine_type": "c4a-standard-2", "disk_size": 25, "min_size": 1, "max_size": 3},
  "theia-arm":     {"machine_type": "c4a-standard-2", "disk_size": 50, "min_size": 1, "max_size": 4},
  "scheduler-arm": {"machine_type": "c4a-standard-1", "disk_size": 75, "min_size": 1, "max_size": 3}
}
```

Keys are the `env` label values (= pool names). Every field is optional with
sane fallbacks; optional extras: `disk_type`, `node_locations` (list of
zones — pools are regional like upstream's, so min/max counts are **per
zone**). Do not rename the keys: the app charts' affinities reference them
verbatim.

## Upstream merge procedure

```bash
git remote add upstream https://github.com/nuonco/gcp-gke-sandbox.git   # once
git fetch upstream
git checkout -b chore/upstream-merge-$(date +%Y%m%d) main
git merge upstream/main
# resolve conflicts — fork files should never conflict; upstream files take
# upstream's side unless a fork feature depends on them (see checklist below)
terraform init -backend=false && terraform validate
# re-verify the load-bearing feature checklist below, then PR to main
```

## Load-bearing feature checklist (re-verify after EVERY upstream merge)

Run each grep; every one must still hit, and the surrounding behavior must
still hold:

```bash
# 1. The fork's pool resources still exist and attach to the cluster resource.
grep -n 'google_container_node_pool" "paradime' paradime_pools.tf

# 2. The cluster resource is still named google_container_cluster.autopilot
#    (misnomer — it is a Standard cluster; paradime_pools.tf references it).
grep -rn 'resource "google_container_cluster"' *.tf

# 3. node_pools_json still exists, is still type string, still jsondecoded.
grep -n 'node_pools_json' paradime_variables.tf paradime_pools.tf

# 4. Upstream's default pool is still x86 and still separate from ours
#    (must NOT grow an env label or arm machine type).
grep -n 'machine_type\|labels' gke.tf

# 5. hyperdisk-balanced is still the pool disk type (C4A hard requirement).
grep -n 'hyperdisk-balanced' paradime_pools.tf

# 6. The env label + env taint pair is still emitted per pool.
grep -n 'env' paradime_pools.tf

# 7. Workload Identity metadata mode still matches upstream's main pool.
grep -n 'GKE_METADATA' gke.tf paradime_pools.tf

# 8. The node service account variable upstream uses is still
#    gke_node_pool_sa_email (paradime_pools.tf reuses it).
grep -rn 'gke_node_pool_sa_email' variables.tf paradime_pools.tf
```

Then `terraform init -backend=false && terraform validate`, once with no
vars and once with a `node_pools_json` override, before merging.
