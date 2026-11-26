#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "$0")/lib.sh"
require_commands kubectl
require_local_kind_context

kubectl -n "$MONITORING_NAMESPACE" get secret grafana-admin \
  -o go-template='{{index .data "admin-password" | base64decode}}{{"\n"}}'
