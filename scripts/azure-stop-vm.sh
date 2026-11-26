#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../versions.env
source "$ROOT_DIR/versions.env"

command -v az >/dev/null 2>&1 || {
  printf 'error: required command not found: az\n' >&2
  exit 1
}

"$ROOT_DIR/scripts/azure-k3s-connect.sh" stop || true
az vm deallocate --resource-group "$AZURE_RESOURCE_GROUP" --name "$AZURE_VM_NAME"
printf 'Deallocated %s. Compute billing stops; the OS disk and public IP remain billable.\n' "$AZURE_VM_NAME"
