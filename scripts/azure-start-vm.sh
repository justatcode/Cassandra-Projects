#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../versions.env
source "$ROOT_DIR/versions.env"

command -v az >/dev/null 2>&1 || {
  printf 'error: required command not found: az\n' >&2
  exit 1
}

az vm start --resource-group "$AZURE_RESOURCE_GROUP" --name "$AZURE_VM_NAME"
az vm show --show-details \
  --resource-group "$AZURE_RESOURCE_GROUP" \
  --name "$AZURE_VM_NAME" \
  --query '{name:name,powerState:powerState,publicIps:publicIps}' \
  -o table
