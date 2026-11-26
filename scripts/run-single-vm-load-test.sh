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

[[ "${CONFIRM_AZURE_LOAD_TEST:-}" == "single-vm" ]] ||
  die "this writes test data at up to 5 operations/second for 2 minutes; rerun with CONFIRM_AZURE_LOAD_TEST=single-vm"

kubectl -n "$CASSANDRA_NAMESPACE" get k8ssandracluster casslab >/dev/null ||
  die "K8ssandraCluster casslab is missing from namespace '$CASSANDRA_NAMESPACE'"
kubectl -n "$CASSANDRA_NAMESPACE" get secret casslab-superuser >/dev/null ||
  die "Cassandra superuser Secret casslab-superuser is missing"

pod_selector='cassandra.datastax.com/datacenter=dc1'
pod_count="$(kubectl -n "$CASSANDRA_NAMESPACE" get pods \
  -l "$pod_selector" -o name | wc -l | tr -d '[:space:]')"
[[ "$pod_count" == "1" ]] ||
  die "expected exactly one Cassandra pod in dc1, found $pod_count"

kubectl -n "$CASSANDRA_NAMESPACE" wait \
  --for=condition=Ready pod -l "$pod_selector" --timeout=60s

job_name=cassandra-stress-single-vm
if kubectl -n "$CASSANDRA_NAMESPACE" get job "$job_name" >/dev/null 2>&1; then
  die "job '$job_name' already exists; remove it with 'make azure-stop-load-test-single-vm' before retrying"
fi

kubectl apply -f "$ROOT_DIR/k8s/cassandra-stress-job-single-vm.yaml"
printf 'Started a 2-minute Cassandra workload capped at 5 writes per second.\n'
printf 'Follow its output with: kubectl -n %s logs -f job/%s\n' \
  "$CASSANDRA_NAMESPACE" "$job_name"
printf 'Stop it early with: make azure-stop-load-test-single-vm\n'
