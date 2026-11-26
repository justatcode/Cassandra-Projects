#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "$0")/lib.sh"
require_commands helm kubectl
require_local_kind_context
ensure_chaos_namespace_filter

helm repo add chaos-mesh https://charts.chaos-mesh.org --force-update
helm repo update chaos-mesh
helm upgrade --install chaos-mesh chaos-mesh/chaos-mesh \
  --version "$CHAOS_MESH_CHART_VERSION" \
  --namespace "$CHAOS_NAMESPACE" --create-namespace \
  --values "$ROOT_DIR/chaos/chaos-mesh-values.yaml" \
  --wait --timeout 10m

printf '\nChaos Mesh is installed with namespace filtering enabled.\n'
printf "Only namespace '%s' is annotated for experiments. No experiment was started.\n" \
  "$CASSANDRA_NAMESPACE"
