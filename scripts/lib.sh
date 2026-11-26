#!/usr/bin/env bash

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../versions.env
source "$ROOT_DIR/versions.env"

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

require_commands() {
  local command_name
  for command_name in "$@"; do
    command -v "$command_name" >/dev/null 2>&1 || die "required command not found: $command_name"
  done
}

require_local_kind_context() {
  require_commands kubectl kind

  local current_context cluster_list api_server
  current_context="$(kubectl config current-context 2>/dev/null || true)"
  [[ "$current_context" == "$KIND_CONTEXT" ]] ||
    die "active context is '${current_context:-unset}', expected '$KIND_CONTEXT'; switch contexts explicitly before continuing"

  cluster_list="$(kind get clusters 2>/dev/null)" ||
    die "cannot query Kind clusters; check that the local Docker-compatible runtime is running"
  printf '%s\n' "$cluster_list" | grep -Fxq "$KIND_CLUSTER_NAME" ||
    die "Kind cluster '$KIND_CLUSTER_NAME' does not exist"

  api_server="$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}' 2>/dev/null)"
  case "$api_server" in
    https://127.0.0.1:*|https://localhost:*)
      ;;
    *)
      die "context '$KIND_CONTEXT' does not point to a loopback API server"
      ;;
  esac
}

ensure_chaos_namespace_filter() {
  local annotation
  annotation="$(kubectl get namespace "$CASSANDRA_NAMESPACE" \
    -o jsonpath='{.metadata.annotations.chaos-mesh\.org/inject}' 2>/dev/null || true)"
  [[ "$annotation" == "enabled" ]] ||
    die "namespace '$CASSANDRA_NAMESPACE' is not explicitly allowed for Chaos Mesh injection"
}
