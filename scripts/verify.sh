#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "$0")/lib.sh"
require_commands kubectl
require_local_kind_context

printf '%s\n' '== Nodes =='
kubectl get nodes -o wide

printf '\n%s\n' '== Cassandra resources =='
kubectl -n "$CASSANDRA_NAMESPACE" get k8ssandracluster,cassandradatacenters,pods,pvc -o wide

printf '\n%s\n' '== Monitoring resources =='
kubectl -n "$MONITORING_NAMESPACE" get pods,servicemonitors,prometheusrules -o wide

if kubectl get namespace "$CHAOS_NAMESPACE" >/dev/null 2>&1; then
  printf '\n%s\n' '== Chaos Mesh resources =='
  kubectl -n "$CHAOS_NAMESPACE" get pods,podchaos
else
  printf '\nChaos Mesh is not installed.\n'
fi
