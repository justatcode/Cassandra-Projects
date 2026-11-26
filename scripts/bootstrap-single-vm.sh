#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../versions.env
source "$ROOT_DIR/versions.env"
# shellcheck source=lib.sh
source "$ROOT_DIR/scripts/lib.sh"
# shellcheck source=azure-k3s-lib.sh
source "$ROOT_DIR/scripts/azure-k3s-lib.sh"

require_commands kubectl openssl
require_single_vm_context

HELM_BIN="${HELM_BIN:-helm}"
require_commands "$HELM_BIN"
HELM_VERSION="$("$HELM_BIN" version --template '{{.Version}}')"
[[ "$HELM_VERSION" == v3.* ]] ||
  die "this lab uses Helm 3; set HELM_BIN to the Helm 3 executable"

"$HELM_BIN" repo add jetstack https://charts.jetstack.io --force-update
"$HELM_BIN" repo add k8ssandra https://helm.k8ssandra.io/stable --force-update
"$HELM_BIN" repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update
"$HELM_BIN" repo update

kubectl apply -f "$ROOT_DIR/k8s/namespaces.yaml"

"$HELM_BIN" upgrade --install cert-manager jetstack/cert-manager \
  --version "$CERT_MANAGER_CHART_VERSION" \
  --namespace cert-manager --create-namespace \
  --set crds.enabled=true \
  --wait --timeout 10m

"$HELM_BIN" upgrade --install k8ssandra-operator k8ssandra/k8ssandra-operator \
  --version "$K8SSANDRA_OPERATOR_CHART_VERSION" \
  --namespace "$CASSANDRA_NAMESPACE" --create-namespace \
  --wait --timeout 10m

kubectl wait --for=condition=Established --timeout=180s \
  crd/k8ssandraclusters.k8ssandra.io
kubectl apply -f "$ROOT_DIR/k8s/cassandra-cluster-single-vm.yaml"

if ! kubectl -n "$MONITORING_NAMESPACE" get secret grafana-admin >/dev/null 2>&1; then
  grafana_password="$(openssl rand -hex 32)"
  kubectl create secret generic grafana-admin \
    --namespace "$MONITORING_NAMESPACE" \
    --from-literal=admin-user=admin \
    --from-literal="admin-password=$grafana_password" \
    --dry-run=client -o yaml |
    kubectl apply -f -
  unset grafana_password
fi

"$HELM_BIN" upgrade --install monitoring prometheus-community/kube-prometheus-stack \
  --version "$PROMETHEUS_STACK_CHART_VERSION" \
  --namespace "$MONITORING_NAMESPACE" --create-namespace \
  --values "$ROOT_DIR/monitoring/kube-prometheus-stack-values.yaml" \
  --values "$ROOT_DIR/monitoring/azure-single-vm-values.yaml" \
  --wait --timeout 15m

kubectl wait --for=condition=Established --timeout=180s \
  crd/prometheusrules.monitoring.coreos.com
kubectl wait --for=condition=Established --timeout=180s \
  crd/servicemonitors.monitoring.coreos.com
kubectl apply -f "$ROOT_DIR/monitoring/cassandra-alerts.yaml"
kubectl apply -f "$ROOT_DIR/monitoring/cassandra-servicemonitor.yaml"
kubectl apply -f "$ROOT_DIR/monitoring/cassandra-dashboard.yaml"
kubectl -n "$CASSANDRA_NAMESPACE" wait \
  --for=condition=Ready pod \
  -l cassandra.datastax.com/datacenter=dc1 \
  --timeout=15m

printf '\nAzure single-VM lab bootstrap completed.\n'
printf 'Chaos Mesh is not installed. Install it separately with: make azure-install-chaos-single-vm\n'
