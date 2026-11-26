#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "$0")/lib.sh"
require_commands kind kubectl
require_local_kind_context

[[ "${CONFIRM_DELETE:-}" == "$KIND_CLUSTER_NAME" ]] ||
  die "cluster deletion removes local Cassandra data; rerun with CONFIRM_DELETE=$KIND_CLUSTER_NAME"

kind delete cluster --name "$KIND_CLUSTER_NAME"
