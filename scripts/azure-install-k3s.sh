#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../versions.env
source "$ROOT_DIR/versions.env"
# shellcheck source=lib.sh
source "$ROOT_DIR/scripts/lib.sh"

require_commands az ssh

SSH_USER="${AZURE_SSH_USER:-azureuser}"
SSH_KEY="${AZURE_SSH_PRIVATE_KEY:-$HOME/.ssh/id_ed25519}"
[[ -r "$SSH_KEY" ]] || die "SSH private key not readable: $SSH_KEY"

VM_STATE="$(az vm show --show-details \
  --resource-group "$AZURE_RESOURCE_GROUP" \
  --name "$AZURE_VM_NAME" \
  --query powerState -o tsv)"
[[ "$VM_STATE" == "VM running" ]] ||
  die "VM is '$VM_STATE'; start it with 'make azure-start' before installing K3s"

PUBLIC_IP="$(az vm show --show-details \
  --resource-group "$AZURE_RESOURCE_GROUP" \
  --name "$AZURE_VM_NAME" \
  --query publicIps -o tsv)"
[[ -n "$PUBLIC_IP" ]] || die "could not read the VM public IP"
SSH_TARGET="$SSH_USER@$PUBLIC_IP"

REMOTE_K3S_VERSION="$(ssh -i "$SSH_KEY" \
  -o IdentitiesOnly=yes \
  -o StrictHostKeyChecking=accept-new \
  "$SSH_TARGET" \
  "sudo k3s --version 2>/dev/null | awk 'NR == 1 {print \$3}'" 2>/dev/null || true)"
if [[ -n "$REMOTE_K3S_VERSION" ]]; then
  [[ "$REMOTE_K3S_VERSION" == "$K3S_VERSION" ]] ||
    die "K3s $REMOTE_K3S_VERSION is already installed; expected $K3S_VERSION"
  ssh -i "$SSH_KEY" \
    -o IdentitiesOnly=yes \
    -o StrictHostKeyChecking=accept-new \
    "$SSH_TARGET" \
    "sudo bash -s" <<'REMOTE'
set -euo pipefail
systemctl is-active --quiet k3s
for attempt in $(seq 1 60); do
  if k3s kubectl get nodes -o name | grep -q '^node/'; then
    break
  fi
  sleep 3
done
k3s kubectl wait --for=condition=Ready nodes --all --timeout=180s
REMOTE
  printf 'K3s %s is installed and the node is Ready on %s.\n' "$K3S_VERSION" "$AZURE_VM_NAME"
  exit 0
fi

printf 'write-kubeconfig-mode: "0600"\nsecrets-encryption: true\ntls-san:\n  - "127.0.0.1"\n  - "%s"\ndisable:\n  - traefik\n  - servicelb\n' "$PUBLIC_IP" |
  ssh -i "$SSH_KEY" \
    -o IdentitiesOnly=yes \
    -o StrictHostKeyChecking=accept-new \
    "$SSH_TARGET" \
    "sudo install -d -m 0755 /etc/rancher/k3s && sudo tee /etc/rancher/k3s/config.yaml >/dev/null"

ssh -i "$SSH_KEY" \
  -o IdentitiesOnly=yes \
  -o StrictHostKeyChecking=accept-new \
  "$SSH_TARGET" \
  "sudo env INSTALL_K3S_VERSION='$K3S_VERSION' INSTALL_K3S_EXEC='server --config /etc/rancher/k3s/config.yaml' bash -s" <<'REMOTE'
set -euo pipefail
curl --fail --silent --show-error --location https://get.k3s.io --output /tmp/k3s-install.sh
sh /tmp/k3s-install.sh
rm -f /tmp/k3s-install.sh
systemctl is-active --quiet k3s
for attempt in $(seq 1 60); do
  if k3s kubectl get nodes -o name | grep -q '^node/'; then
    break
  fi
  sleep 3
done
k3s kubectl wait --for=condition=Ready node --all --timeout=180s
REMOTE

printf 'Installed K3s %s on %s.\n' "$K3S_VERSION" "$AZURE_VM_NAME"
printf 'Continue with: make azure-connect\n'
