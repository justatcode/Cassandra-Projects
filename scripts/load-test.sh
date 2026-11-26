#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "$0")/lib.sh"
require_commands kubectl
require_local_kind_context

kubectl -n "$CASSANDRA_NAMESPACE" get k8ssandracluster casslab >/dev/null
kubectl -n "$CASSANDRA_NAMESPACE" wait \
  --for=condition=Ready pod \
  -l cassandra.datastax.com/datacenter=dc1 \
  --timeout=5m

kubectl -n "$CASSANDRA_NAMESPACE" delete job cassandra-stress \
  --ignore-not-found --wait=true
kubectl apply -f "$ROOT_DIR/k8s/cassandra-stress-job.yaml"

if ! kubectl -n "$CASSANDRA_NAMESPACE" wait \
  --for=condition=Ready pod \
  -l app.kubernetes.io/name=cassandra-stress \
  --timeout=5m; then
  kubectl -n "$CASSANDRA_NAMESPACE" logs job/cassandra-stress || true
  die "the Cassandra stress job did not start"
fi

printf 'The bounded Cassandra stress workload is running for up to 10 minutes.\n'
printf 'Stop it earlier with: make stop-load-test\n'
