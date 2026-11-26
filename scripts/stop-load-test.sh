#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "$0")/lib.sh"
require_commands kubectl
require_local_kind_context

kubectl -n "$CASSANDRA_NAMESPACE" delete job cassandra-stress \
  --ignore-not-found --wait=true
