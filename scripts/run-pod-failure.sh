#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "$0")/lib.sh"
require_commands kubectl
require_local_kind_context
ensure_chaos_namespace_filter

[[ "${CONFIRM_CHAOS:-}" == "pod-failure" ]] ||
  die "this starts a 60-second Cassandra pod failure; rerun with CONFIRM_CHAOS=pod-failure"

kubectl get crd podchaos.chaos-mesh.org >/dev/null 2>&1 ||
  die "Chaos Mesh is not installed; run 'make install-chaos' first"

pod_selector='cassandra.datastax.com/datacenter=dc1'
pod_count="$(kubectl -n "$CASSANDRA_NAMESPACE" get pods \
  -l "$pod_selector" -o name | wc -l | tr -d '[:space:]')"
[[ "$pod_count" == "3" ]] ||
  die "expected exactly three Cassandra pods in dc1, found $pod_count"

kubectl -n "$CASSANDRA_NAMESPACE" wait \
  --for=condition=Ready pod -l "$pod_selector" --timeout=60s

kubectl -n "$CHAOS_NAMESPACE" delete podchaos cassandra-pod-failure \
  --ignore-not-found --wait=true
kubectl apply -f "$ROOT_DIR/chaos/experiments/cassandra-pod-failure.yaml"
printf 'Started one 60-second Cassandra pod-failure experiment.\n'
