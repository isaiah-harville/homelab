#!/usr/bin/env bash
# Passes only when it is safe for Omni to roll the nodes: no Talos or
# Kubernetes upgrade in progress, the cluster ready, and every attached
# Longhorn volume healthy. Needs omnictl (OMNI_ENDPOINT and
# OMNI_SERVICE_ACCOUNT_KEY) and kubectl.
set -euo pipefail
cluster=${CLUSTER:-homelab}
done_phase=2
failures=()

for kind in talosupgradestatus kubernetesupgradestatus; do
  phase=$(omnictl get "$kind" "$cluster" -o jsonpath='{.spec.phase}')
  status=$(omnictl get "$kind" "$cluster" -o jsonpath='{.spec.status}')
  [[ $phase == "$done_phase" ]] || failures+=("$kind is in phase $phase, not done: $status")
done

ready=$(omnictl get clusterstatus "$cluster" -o jsonpath='{.spec.ready}')
[[ $ready == true ]] || failures+=("Omni reports cluster $cluster not ready")

unhealthy=$(kubectl get volumes.longhorn.io -n longhorn-system -o jsonpath='{range .items[?(@.status.state=="attached")]}{.metadata.name}={.status.robustness}{"\n"}{end}' |
  grep -v '=healthy$' || true)
[[ -z $unhealthy ]] || failures+=("Longhorn volumes not healthy: $(tr '\n' ' ' <<< "$unhealthy")")

if ((${#failures[@]})); then
  printf 'upgrade gate: %s\n' "${failures[@]}" >&2
  exit 1
fi
echo "upgrade gate: no upgrade running, cluster ready, Longhorn healthy"
