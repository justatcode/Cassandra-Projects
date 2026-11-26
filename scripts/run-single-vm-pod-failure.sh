#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../versions.env
source "$ROOT_DIR/versions.env"
# shellcheck source=lib.sh
source "$ROOT_DIR/scripts/lib.sh"
# shellcheck source=azure-k3s-lib.sh
source "$ROOT_DIR/scripts/azure-k3s-lib.sh"

require_commands kubectl
require_single_vm_context
ensure_chaos_namespace_filter

[[ "${CONFIRM_CHAOS:-}" == "single-vm-pod-failure" ]] ||
  die "this makes the only Cassandra pod unavailable for 60 seconds; rerun with CONFIRM_CHAOS=single-vm-pod-failure"

kubectl get crd podchaos.chaos-mesh.org >/dev/null 2>&1 ||
  die "Chaos Mesh is not installed; run 'make azure-install-chaos-single-vm' first"

pod_selector='cassandra.datastax.com/datacenter=dc1'
pod_count="$(kubectl -n "$CASSANDRA_NAMESPACE" get pods \
  -l "$pod_selector" -o name | wc -l | tr -d '[:space:]')"
[[ "$pod_count" == "1" ]] ||
  die "expected exactly one Cassandra pod in dc1, found $pod_count"

kubectl -n "$CASSANDRA_NAMESPACE" wait \
  --for=condition=Ready pod -l "$pod_selector" --timeout=60s
kubectl -n "$CHAOS_NAMESPACE" delete podchaos cassandra-pod-failure \
  --ignore-not-found --wait=true
kubectl apply -f "$ROOT_DIR/chaos/experiments/cassandra-pod-failure-single-vm.yaml"
printf 'Started the 60-second single-VM Cassandra pod-failure experiment.\n'
