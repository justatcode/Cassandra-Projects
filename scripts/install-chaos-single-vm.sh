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

HELM_BIN="${HELM_BIN:-helm}"
require_commands "$HELM_BIN"
HELM_VERSION="$("$HELM_BIN" version --template '{{.Version}}')"
[[ "$HELM_VERSION" == v3.* ]] ||
  die "this lab uses Helm 3; set HELM_BIN to the Helm 3 executable"

"$HELM_BIN" repo add chaos-mesh https://charts.chaos-mesh.org --force-update
"$HELM_BIN" repo update chaos-mesh
"$HELM_BIN" upgrade --install chaos-mesh chaos-mesh/chaos-mesh \
  --version "$CHAOS_MESH_CHART_VERSION" \
  --namespace "$CHAOS_NAMESPACE" --create-namespace \
  --values "$ROOT_DIR/chaos/chaos-mesh-k3s-values.yaml" \
  --wait --timeout 10m

printf '\nChaos Mesh is installed with namespace filtering enabled.\n'
printf "Only namespace '%s' is annotated for experiments. No experiment was started.\n" \
  "$CASSANDRA_NAMESPACE"
