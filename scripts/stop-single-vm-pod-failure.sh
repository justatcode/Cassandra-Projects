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

kubectl -n "$CHAOS_NAMESPACE" delete podchaos cassandra-pod-failure \
  --ignore-not-found --wait=true
