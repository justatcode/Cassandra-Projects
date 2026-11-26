# Cassandra on-call lab

A local-first training lab for operating a real, three-node Cassandra cluster. It combines K8ssandra Operator, Prometheus/Grafana/Alertmanager, and an optional Chaos Mesh install. The Kubernetes cluster runs in Kind through a local Docker-compatible runtime.

The lab is deliberately separated from cloud deployment. It does not create GCP resources, send alerts to external services, or run chaos experiments during setup. All experiments target the dedicated `cassandra-lab` namespace.

## What is included

- Cassandra 5.0.9 managed by K8ssandra Operator 1.34.0.
- Local persistent volumes using Rancher Local Path Provisioner.
- Prometheus, Grafana, and Alertmanager with Cassandra pod readiness and restart alerts.
- Optional Chaos Mesh 2.8.8 with namespace filtering enabled.
- A short, explicit, 60-second Cassandra pod-failure exercise and an incident runbook.
- Scripts that refuse to act unless the active Kubernetes context is the local `kind-cassandra-lab` cluster.

There is no single turnkey project that covers both Cassandra operations and on-call training. This repository assembles maintained components and adds a small local scenario layer.

## Requirements

- macOS with Docker Desktop or OrbStack running and `docker info` succeeding.
- `kubectl`, Helm, Kind, Bash, and OpenSSL.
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

## GKE path

No GCP manifests or provisioning commands are included. The next step for a cloud version is a separately reviewed GKE Standard overlay with cloud storage, resource sizing, IAM, network policy, and a credential-backed notification receiver. K8ssandra's GKE guide validates Standard clusters; it does not validate Autopilot:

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
