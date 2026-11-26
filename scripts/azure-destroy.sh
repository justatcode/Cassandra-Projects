#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../versions.env
source "$ROOT_DIR/versions.env"

command -v az >/dev/null 2>&1 || {
  printf 'error: required command not found: az\n' >&2
  exit 1
}

[[ "${CONFIRM_AZURE_DELETE:-}" == "$AZURE_RESOURCE_GROUP" ]] || {
  printf 'error: deletion permanently removes the VM, public IP, and Cassandra data\n' >&2
  printf 'rerun with CONFIRM_AZURE_DELETE=%s\n' "$AZURE_RESOURCE_GROUP" >&2
  exit 1
}

PURPOSE="$(az group show --name "$AZURE_RESOURCE_GROUP" --query tags.purpose -o tsv)"
[[ "$PURPOSE" == "cassandra-oncall-lab" ]] || {
  printf 'error: resource group is not tagged as this lab; refusing to delete it\n' >&2
  exit 1
}

"$ROOT_DIR/scripts/azure-k3s-connect.sh" stop || true
az group delete --name "$AZURE_RESOURCE_GROUP" --yes --no-wait
printf 'Deletion of %s was submitted. Azure will remove its resources and data.\n' "$AZURE_RESOURCE_GROUP"
