# Cassandra on-call lab

A local-first training lab for operating Cassandra. It combines K8ssandra Operator, Prometheus/Grafana/Alertmanager, and an optional Chaos Mesh install. Run the three-node version in Kind or the reduced one-node version on a single Azure VM with K3s.

The lab is deliberately separated from cloud deployment. It does not create GCP resources, send alerts to external services, or run chaos experiments during setup. All experiments target the dedicated `cassandra-lab` namespace.

## What is included

- Cassandra 5.0.9 managed by K8ssandra Operator 1.34.0.
- Local persistent volumes using Rancher Local Path Provisioner.
- Prometheus, Grafana, and Alertmanager with Cassandra metrics, a Cassandra dashboard, and pod readiness and restart alerts.
- Optional Chaos Mesh 2.8.8 with namespace filtering enabled.
- A short, explicit, 60-second Cassandra pod-failure exercise and an incident runbook.
- Scripts that refuse to act unless the active Kubernetes context is the local `kind-cassandra-lab` cluster.
- A separate single-VM K3s deployment for Azure. It runs one Cassandra pod and keeps the Kubernetes API and dashboards off the public network.

There is no single turnkey project that covers both Cassandra operations and on-call training. This repository assembles maintained components and adds a small local scenario layer.

## Lightweight setup

For a single Cassandra node and a small REST API without Kubernetes or monitoring, see [the Cassandra lite setup](lite/README.md). It runs with Docker Compose and publishes status and notification endpoints on localhost.

## Requirements

- macOS with Docker Desktop or OrbStack running and `docker info` succeeding.
- `kubectl`, Helm 3, Kind, Bash, and OpenSSL.
- At least 16 GiB host memory and 20 GiB free disk space are recommended. Cassandra, monitoring, and Kubernetes node images share the host's resources.

The current setup uses four Kind containers: one control plane and three workers. It creates three Cassandra pods with 512 MiB JVM heaps and 2 GiB local PVC requests. Kind's local storage is for disposable lab data, not backups or production use.

## Start the lab

The commands below create local resources only. `make cluster-up` creates a Kind cluster. `make bootstrap` installs the database and monitoring stack. Chaos Mesh is a separate, opt-in install because its daemon runs with elevated permissions inside the Kind node containers.

```sh
make check-tools
make cluster-up
make bootstrap
make verify
```

If the cluster already exists and another Kubernetes context is active, switch explicitly before running setup:

```sh
kubectl config use-context kind-cassandra-lab
```

The bootstrap script installs pinned chart versions from their upstream Helm repositories. It creates a random Grafana password in a Kubernetes Secret and does not write credentials to this repository. Retrieve it only when needed:

```sh
make grafana-password
kubectl -n monitoring port-forward svc/monitoring-grafana 3000:80
```

Open `http://127.0.0.1:3000` and sign in as `admin`. The password target prints the generated password to the terminal.

Open the **Cassandra Lab** dashboard from Dashboards. It shows Cassandra scrape health, table data on disk, client request rate, and pending work. The request-rate panel is most useful while a workload is active; an idle lab may show only a small baseline.

## Cassandra status API

The local read-only API reports K8ssandra cluster state, datacenter conditions, and Cassandra pod readiness. It offers a REST snapshot endpoint and a Server-Sent Events stream for periodic updates. The active context must be one of the two lab contexts; the API binds to `127.0.0.1`.

```sh
CASSANDRA_STATUS_INTERVAL=1m make cassandra-status-api
```

The default interval is one minute. Configure it with `5s`, `10s`, `1m`, `2m`, `5m`, or `10m`. In another terminal, request the latest snapshot or follow periodic events:

```sh
curl http://127.0.0.1:8081/api/v1/cassandra/status
curl -N http://127.0.0.1:8081/api/v1/cassandra/events
curl http://127.0.0.1:8081/api/v1/config
```

Set `KUBECONFIG` to the lab kubeconfig before starting the API. On Azure, the `make azure-connect` SSH tunnel must be active.

## Generate workload and observe alerts

Start a bounded, low-rate write workload against the disposable Cassandra cluster:

```sh
make load-test
```

This starts a client Job separate from the Cassandra pods. It uses the generated superuser Secret, writes at up to 20 operations per second with two threads, and stops after 10 minutes. It does not print the credentials. Stop it early with `make stop-load-test`.

The Job uses `cassandra-stress` to generate a reproducible lab workload. Apache Cassandra marks that tool as deprecated and recommends NoSQLBench for benchmarking. Do not use this Job to benchmark a production cluster.

Open the Prometheus and Alertmanager services with port-forwarding if you want to inspect query and alert state:

```sh
kubectl -n monitoring port-forward svc/monitoring-kube-prometheus-prometheus 9090:9090
kubectl -n monitoring port-forward svc/monitoring-kube-prometheus-alertmanager 9093:9093
```

Service names can vary with Helm chart changes. Check `kubectl get svc -n monitoring` if a port-forward target is not found.

## Run the contained pod-failure exercise

First confirm the Cassandra pods are healthy and the workload is running. Install Chaos Mesh, which enables fault injection only in the annotated `cassandra-lab` namespace:

```sh
make install-chaos
```

The experiment is not applied by installation. The launcher checks that all three Cassandra pods are Ready and replaces any completed copy of the experiment. To start the single-pod failure for 60 seconds, explicitly confirm the action:

```sh
CONFIRM_CHAOS=pod-failure make run-pod-failure
```

Chaos Mesh automatically ends the fault after 60 seconds. To stop it sooner:

```sh
make stop-pod-failure
```

Read [the pod-unavailable runbook](scenarios/pod-unavailable.md) before running the exercise. It covers expected signals, responder checks, and recovery. Do not reuse the Chaos Mesh configuration outside this disposable Kind cluster.

For a tabletop exercise that does not change the cluster or emit real alerts, use [the simulated write-timeout scenario](scenarios/simulated-write-timeout.md). Its messages are explicitly labeled as simulated.

## Stop and remove the local cluster

Cluster deletion removes the local Cassandra PVC data. It requires an explicit confirmation:

```sh
CONFIRM_DELETE=cassandra-lab make cluster-down
```

## Azure single-VM K3s lab

The Azure version runs one K3s server and one Cassandra pod in a dedicated resource group. It keeps the Kubernetes API and dashboards off the public network. This is not multi-node AKS and does not cover node failover or Cassandra recovery across hosts.

See [the Azure single-VM guide](docs/azure-single-vm.md) for prerequisites and the full create, connect, bootstrap, operate, stop, and delete workflow. `make azure-stop` deallocates the VM but leaves the OS disk and static public IP, which can still incur charges. `make azure-destroy` removes the dedicated resource group and its data.

## GKE path

No GCP manifests or provisioning commands are included. A future GKE Standard overlay would need cloud storage, resource sizing, IAM, network policy, and a credential-backed notification receiver. K8ssandra's GKE guide validates Standard clusters; it does not validate Autopilot:

- [K8ssandra local Helm install](https://docs.k8ssandra.io/install/local/single-cluster-helm/)
- [K8ssandra GKE guide](https://docs.k8ssandra.io/install/gke/)
- [K8ssandra Prometheus and Grafana guide](https://docs.k8ssandra.io/tasks/monitor/prometheus-grafana/)
- [K8ssandra Cassandra metrics endpoints](https://docs.k8ssandra.io/tasks/monitor/metrics-endpoints/)
- [Chaos Mesh installation](https://chaos-mesh.org/docs/production-installation-using-helm/)
- [Chaos Mesh namespace filtering](https://chaos-mesh.org/docs/configure-enabled-namespace/)
- [Apache Cassandra downloads](https://cassandra.apache.org/_/download.html)

## Version pins

Chart versions are pinned in [`versions.env`](versions.env). Cassandra 5.0.9 is pinned in [`k8s/cassandra-cluster.yaml`](k8s/cassandra-cluster.yaml). Check upstream release pages before changing them. In particular, verify the K8ssandra Cassandra image and metrics endpoint compatibility together.

## Safety boundaries

- No GCP resources are created or modified.
- No setup command writes to GitHub. Helm downloads charts and container images from upstream repositories.
- No alerts are routed to Slack, email, PagerDuty, or another external destination.
- Chaos Mesh is opt-in, scope-filtered, and not given a running experiment by default.
- `make cluster-down` deletes the local cluster and its data only after an explicit confirmation.
- Azure resources are confined to `rg-cassandra-k3s-lab`. SSH access is limited to one source CIDR, and K3s services are reached through an SSH tunnel.
- `make azure-stop` deallocates compute without deleting the VM or its data. `make azure-destroy` deletes the dedicated resource group only after an explicit confirmation.
