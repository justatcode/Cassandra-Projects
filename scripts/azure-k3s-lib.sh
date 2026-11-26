#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

AZURE_KUBECONFIG="${KUBECONFIG:-$HOME/.kube/cassandra-azure-k3s.yaml}"

require_single_vm_context() {
  require_commands kubectl
  [[ -f "$AZURE_KUBECONFIG" ]] ||
    die "Azure kubeconfig not found at '$AZURE_KUBECONFIG'; run 'make azure-connect' first"
  export KUBECONFIG="$AZURE_KUBECONFIG"

  local current_context api_server node_count
  current_context="$(kubectl config current-context 2>/dev/null || true)"
  [[ "$current_context" == "$AZURE_K3S_CONTEXT" ]] ||
    die "active context is '${current_context:-unset}', expected '$AZURE_K3S_CONTEXT'"

  api_server="$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}' 2>/dev/null)"
  [[ "$api_server" == "https://127.0.0.1:16443" ]] ||
    die "Azure kubeconfig must use the local SSH tunnel at https://127.0.0.1:16443"

  node_count="$(kubectl get nodes -o name 2>/dev/null | wc -l | tr -d '[:space:]')" ||
    die "cannot reach the single-VM K3s API; run 'make azure-connect' and check the VM state"
  [[ "$node_count" == "1" ]] ||
    die "expected one K3s node, found $node_count"
}
