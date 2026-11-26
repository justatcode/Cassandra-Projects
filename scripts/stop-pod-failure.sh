#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "$0")/lib.sh"
require_commands kubectl
require_local_kind_context

kubectl delete -f "$ROOT_DIR/chaos/experiments/cassandra-pod-failure.yaml" \
  --ignore-not-found
