#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "$0")/lib.sh"
require_commands helm kubectl openssl
require_local_kind_context

helm repo add jetstack https://charts.jetstack.io --force-update
helm repo add k8ssandra https://helm.k8ssandra.io/stable --force-update
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update
helm repo update

kubectl apply -f "$ROOT_DIR/k8s/namespaces.yaml"

helm upgrade --install cert-manager jetstack/cert-manager \
  --version "$CERT_MANAGER_CHART_VERSION" \
  --namespace cert-manager --create-namespace \
  --set crds.enabled=true \
  --wait --timeout 10m

helm upgrade --install local-path-provisioner \
  oci://ghcr.io/rancher/local-path-provisioner/charts/local-path-provisioner \
  --version "$LOCAL_PATH_CHART_VERSION" \
  --namespace local-path-storage --create-namespace \
  --set storageClass.name=local-path \
  --set storageClass.defaultClass=false \
  --wait --timeout 10m

kubectl get storageclass local-path >/dev/null ||
  die "local-path StorageClass was not created"

helm upgrade --install k8ssandra-operator k8ssandra/k8ssandra-operator \
  --version "$K8SSANDRA_OPERATOR_CHART_VERSION" \
  --namespace "$CASSANDRA_NAMESPACE" --create-namespace \
  --wait --timeout 10m

kubectl wait --for=condition=Established --timeout=180s \
  crd/k8ssandraclusters.k8ssandra.io
kubectl apply -f "$ROOT_DIR/k8s/cassandra-cluster.yaml"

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

helm repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update
helm upgrade --install monitoring prometheus-community/kube-prometheus-stack \
  --version "$PROMETHEUS_STACK_CHART_VERSION" \
  --namespace "$MONITORING_NAMESPACE" --create-namespace \
  --values "$ROOT_DIR/monitoring/kube-prometheus-stack-values.yaml" \
  --wait --timeout 15m

kubectl wait --for=condition=Established --timeout=180s \
  crd/prometheusrules.monitoring.coreos.com
kubectl wait --for=condition=Established --timeout=180s \
  crd/servicemonitors.monitoring.coreos.com
kubectl apply -f "$ROOT_DIR/monitoring/cassandra-alerts.yaml"
kubectl apply -f "$ROOT_DIR/monitoring/cassandra-servicemonitor.yaml"
kubectl apply -f "$ROOT_DIR/monitoring/cassandra-dashboard.yaml"

printf '\nBootstrap completed. Check progress with: make verify\n'
printf 'Chaos Mesh is not installed. Install it separately with: make install-chaos\n'
