#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "$0")/lib.sh"
require_commands docker kind kubectl

docker info >/dev/null 2>&1 ||
  die "Docker is not ready; start OrbStack or Docker Desktop, then confirm 'docker info' succeeds"

cluster_list="$(kind get clusters)"
if printf '%s\n' "$cluster_list" | grep -Fxq "$KIND_CLUSTER_NAME"; then
  printf "Kind cluster '%s' already exists.\n" "$KIND_CLUSTER_NAME"
  current_context="$(kubectl config current-context 2>/dev/null || true)"
  if [[ "$current_context" != "$KIND_CONTEXT" ]]; then
    printf "Active context is '%s'. Switch explicitly with: kubectl config use-context %s\n" \
      "${current_context:-unset}" "$KIND_CONTEXT"
  fi
  exit 0
fi

kind create cluster --config "$ROOT_DIR/infra/kind-cluster.yaml" --wait 5m
printf "\nCreated the local cluster. Active context: "
kubectl config current-context
