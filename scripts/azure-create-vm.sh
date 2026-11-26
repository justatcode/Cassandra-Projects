#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../versions.env
source "$ROOT_DIR/versions.env"
# shellcheck source=lib.sh
source "$ROOT_DIR/scripts/lib.sh"

require_commands az python3

[[ "${CONFIRM_AZURE_CREATE:-}" == "$AZURE_RESOURCE_GROUP" ]] ||
  die "this creates billable Azure resources; rerun with CONFIRM_AZURE_CREATE=$AZURE_RESOURCE_GROUP"

SSH_SOURCE_CIDR="${AZURE_SSH_SOURCE_CIDR:-}"
[[ -n "$SSH_SOURCE_CIDR" ]] ||
  die "set AZURE_SSH_SOURCE_CIDR to a trusted public IPv4 address with /32, such as 203.0.113.7/32"
python3 - "$SSH_SOURCE_CIDR" <<'PY' ||
import ipaddress
import sys

try:
    network = ipaddress.ip_network(sys.argv[1], strict=True)
except ValueError as error:
    raise SystemExit(f"invalid AZURE_SSH_SOURCE_CIDR: {error}")

if network.version != 4 or network.prefixlen != 32:
    raise SystemExit("AZURE_SSH_SOURCE_CIDR must be one public IPv4 address with /32")
if not network.network_address.is_global:
    raise SystemExit("AZURE_SSH_SOURCE_CIDR must be a public IPv4 address")
PY
  die "invalid AZURE_SSH_SOURCE_CIDR"

AZURE_VM_SIZE="${AZURE_VM_SIZE:-Standard_D4as_v4}"
case "$AZURE_VM_SIZE" in
  Standard_D4as_v4)
    VM_CORES=4
    VM_FAMILY=standardDASv4Family
    ;;
  Standard_B2as_v2)
    VM_CORES=2
    VM_FAMILY=standardBasv2Family
    ;;
  *)
    die "supported sizes are Standard_D4as_v4 and Standard_B2as_v2"
    ;;
esac

SUBSCRIPTION_NAME="$(az account show --query name -o tsv)"
SUBSCRIPTION_STATE="$(az account show --query state -o tsv)"
[[ "$SUBSCRIPTION_NAME" == "Azure for Students" && "$SUBSCRIPTION_STATE" == "Enabled" ]] ||
  die "active subscription must be the enabled Azure for Students subscription"

SSH_PUBLIC_KEY="${AZURE_SSH_PUBLIC_KEY:-$HOME/.ssh/id_ed25519.pub}"
[[ -r "$SSH_PUBLIC_KEY" ]] || die "SSH public key not readable: $SSH_PUBLIC_KEY"

if [[ "$(az group exists --name "$AZURE_RESOURCE_GROUP" -o tsv)" == "true" ]]; then
  EXISTING_PURPOSE="$(az group show --name "$AZURE_RESOURCE_GROUP" --query tags.purpose -o tsv 2>/dev/null || true)"
  [[ "$EXISTING_PURPOSE" == "cassandra-oncall-lab" ]] ||
    die "resource group '$AZURE_RESOURCE_GROUP' already exists and is not tagged for this lab"
else
  az group create \
    --name "$AZURE_RESOURCE_GROUP" \
    --location "$AZURE_LOCATION" \
    --tags purpose=cassandra-oncall-lab managedBy=repo
fi

USAGE="$(az vm list-usage --location "$AZURE_LOCATION" \
  --query "[?name.value=='cores' || name.value=='$VM_FAMILY'].[name.value,currentValue,limit]" -o tsv)"
TOTAL_CURRENT="$(printf '%s\n' "$USAGE" | awk '$1 == "cores" {print $2}')"
TOTAL_LIMIT="$(printf '%s\n' "$USAGE" | awk '$1 == "cores" {print $3}')"
FAMILY_CURRENT="$(printf '%s\n' "$USAGE" | awk -v family="$VM_FAMILY" '$1 == family {print $2}')"
FAMILY_LIMIT="$(printf '%s\n' "$USAGE" | awk -v family="$VM_FAMILY" '$1 == family {print $3}')"
[[ -n "$TOTAL_CURRENT" && -n "$TOTAL_LIMIT" && -n "$FAMILY_CURRENT" && -n "$FAMILY_LIMIT" ]] ||
  die "could not read regional or VM-family quota in $AZURE_LOCATION"
(( TOTAL_CURRENT + VM_CORES <= TOTAL_LIMIT )) ||
  die "VM needs $VM_CORES vCPUs but regional quota has only $((TOTAL_LIMIT - TOTAL_CURRENT)) available"
(( FAMILY_CURRENT + VM_CORES <= FAMILY_LIMIT )) ||
  die "VM needs $VM_CORES vCPUs but $VM_FAMILY has only $((FAMILY_LIMIT - FAMILY_CURRENT)) available"

SKU_INFO="$(az vm list-skus \
  --location "$AZURE_LOCATION" \
  --resource-type virtualMachines \
  --size "$AZURE_VM_SIZE" \
  --query "[?name=='$AZURE_VM_SIZE'].{restrictions:restrictions}" \
  -o json)"
SKU_ALLOWED="$(python3 -c 'import json,sys; skus=json.loads(sys.argv[1]); print("true" if len(skus)==1 and not skus[0].get("restrictions") else "false")' "$SKU_INFO")"
[[ "$SKU_ALLOWED" == "true" ]] ||
  die "Azure does not currently list $AZURE_VM_SIZE as unrestricted in $AZURE_LOCATION for this subscription"

az deployment group create \
  --resource-group "$AZURE_RESOURCE_GROUP" \
  --name cassandra-k3s-lab \
  --template-file "$ROOT_DIR/infra/azure-k3s/main.bicep" \
  --parameters \
    adminSshPublicKey="$(<"$SSH_PUBLIC_KEY")" \
    sshSourceAddressPrefix="$SSH_SOURCE_CIDR" \
    vmSize="$AZURE_VM_SIZE" \
  --only-show-errors \
  --output none

PUBLIC_IP="$(az vm show --show-details \
  --resource-group "$AZURE_RESOURCE_GROUP" \
  --name "$AZURE_VM_NAME" \
  --query publicIps -o tsv)"
[[ -n "$PUBLIC_IP" ]] || die "VM deployment finished but Azure did not return a public IP"

printf 'Created %s in %s with size %s.\n' "$AZURE_VM_NAME" "$AZURE_LOCATION" "$AZURE_VM_SIZE"
printf 'SSH is allowed only from %s. VM public IP: %s\n' "$SSH_SOURCE_CIDR" "$PUBLIC_IP"
printf 'Compute is billable while running. Continue with: make azure-install-k3s\n'
