#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../versions.env
source "$ROOT_DIR/versions.env"
# shellcheck source=lib.sh
source "$ROOT_DIR/scripts/lib.sh"

require_commands az ssh kubectl python3

ACTION="${1:-}"
[[ "$ACTION" == "start" || "$ACTION" == "stop" || "$ACTION" == "status" ]] ||
  die "usage: $0 start|stop|status"

SSH_USER="${AZURE_SSH_USER:-azureuser}"
SSH_KEY="${AZURE_SSH_PRIVATE_KEY:-$HOME/.ssh/id_ed25519}"
KUBECONFIG_PATH="${AZURE_KUBECONFIG_PATH:-$HOME/.kube/cassandra-azure-k3s.yaml}"
CONTROL_SOCKET="$HOME/.ssh/cm-cassandra-k3s"
[[ -r "$SSH_KEY" ]] || die "SSH private key not readable: $SSH_KEY"

PUBLIC_IP="$(az vm show --show-details \
  --resource-group "$AZURE_RESOURCE_GROUP" \
  --name "$AZURE_VM_NAME" \
  --query publicIps -o tsv)"
[[ -n "$PUBLIC_IP" ]] || die "could not read the VM public IP"
SSH_TARGET="$SSH_USER@$PUBLIC_IP"

case "$ACTION" in
  start)
    mkdir -p "$HOME/.kube" "$HOME/.ssh"
    chmod 700 "$HOME/.kube" "$HOME/.ssh"

    if ! ssh -S "$CONTROL_SOCKET" -O check "$SSH_TARGET" >/dev/null 2>&1; then
      rm -f "$CONTROL_SOCKET"
      ssh -i "$SSH_KEY" \
        -o IdentitiesOnly=yes \
        -o StrictHostKeyChecking=accept-new \
        -o ServerAliveInterval=60 \
        -o ServerAliveCountMax=3 \
        -M -S "$CONTROL_SOCKET" -fN \
        -L 127.0.0.1:16443:127.0.0.1:6443 \
        "$SSH_TARGET"
    fi

    TEMP_KUBECONFIG="$(mktemp)"
    trap 'rm -f "$TEMP_KUBECONFIG"' EXIT
    ssh -i "$SSH_KEY" \
      -o IdentitiesOnly=yes \
      -o StrictHostKeyChecking=accept-new \
      "$SSH_TARGET" 'sudo cat /etc/rancher/k3s/k3s.yaml' >"$TEMP_KUBECONFIG"

    python3 - "$TEMP_KUBECONFIG" "$KUBECONFIG_PATH" <<'PY'
from pathlib import Path
import os
import sys

source = Path(sys.argv[1])
destination = Path(sys.argv[2])
contents = source.read_text()
old_server = "https://127.0.0.1:6443"
new_server = "https://127.0.0.1:16443"
if old_server not in contents:
    raise SystemExit("K3s kubeconfig did not contain the expected local API endpoint")

contents = contents.replace(old_server, new_server)
destination.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
destination.write_text(contents)
os.chmod(destination, 0o600)
PY
    kubectl --kubeconfig "$KUBECONFIG_PATH" config rename-context default "$AZURE_K3S_CONTEXT" >/dev/null
    kubectl --kubeconfig "$KUBECONFIG_PATH" config use-context "$AZURE_K3S_CONTEXT" >/dev/null
    kubectl --kubeconfig "$KUBECONFIG_PATH" get nodes
    printf 'Kubeconfig is stored at %s with mode 0600.\n' "$KUBECONFIG_PATH"
    printf 'SSH tunnel is active on 127.0.0.1:16443. Stop it with: %s stop\n' "$0"
    ;;
  stop)
    if ssh -S "$CONTROL_SOCKET" -O check "$SSH_TARGET" >/dev/null 2>&1; then
      ssh -S "$CONTROL_SOCKET" -O exit "$SSH_TARGET" >/dev/null
      printf 'Closed the K3s SSH tunnel.\n'
    else
      rm -f "$CONTROL_SOCKET"
      printf 'No K3s SSH tunnel was running.\n'
    fi
    ;;
  status)
    if ssh -S "$CONTROL_SOCKET" -O check "$SSH_TARGET" >/dev/null 2>&1; then
      printf 'K3s SSH tunnel is active.\n'
    else
      printf 'K3s SSH tunnel is not active.\n'
      exit 1
    fi
    ;;
esac
