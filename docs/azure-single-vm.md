# Azure single-VM K3s lab

This guide covers the complete lifecycle of the Azure lab in this repository. It creates a single Ubuntu VM in the dedicated `rg-cassandra-k3s-lab` resource group, installs K3s and one Cassandra pod, and adds local-only monitoring access.

This lab is not multi-node AKS. It cannot teach node failover or Cassandra replica recovery across hosts. If the only Cassandra pod stops, the database is unavailable until Kubernetes restarts it.

## Resources and cost

The deployment creates a `Standard_D4as_v4` VM in Austria East, a 64 GiB Standard SSD OS disk, a static public IP, a VNet, subnet, NIC, and NSG. The NSG allows SSH only from the one public IPv4 address you provide. The K3s API, Grafana, Prometheus, and Alertmanager are not open to the public internet.

When checked, the public Linux VM rate for `Standard_D4as_v4` in Austria East was $0.208 per running hour, about $151.84 for 730 hours. That estimate excludes the disk, public IP, and network transfer. Azure for Students has a limited credit balance, so check the Azure portal's Cost Management page for current usage and rates.

`make azure-stop` deallocates the VM. It stops VM compute charges, but the managed disk and static public IP remain and may still cost money. To remove the lab's remaining billable resources, delete its resource group with `make azure-destroy`. That permanently deletes the VM and Cassandra data. Azure may still post charges that accrued before deletion.

The scripts also accept `Standard_B2as_v2` (2 vCPUs, 8 GiB RAM), which had a public rate of $0.0864 per running hour when checked. Its lower memory headroom has not been tested with this full stack. Choose the size before creating the VM; the create script does not resize an existing VM.

## Prerequisites

Use macOS with Homebrew, or install equivalent tools for your operating system:

```sh
brew install azure-cli kubectl helm@3
```

The scripts also use `ssh`, `python3`, and `openssl`. Keep your SSH private key and Kubernetes kubeconfig outside this repository. The create script uses `~/.ssh/id_ed25519.pub` and `~/.ssh/id_ed25519` by default. If you do not have that key pair, create it once:

```sh
ssh-keygen -t ed25519 -f "$HOME/.ssh/id_ed25519"
```

Sign in to Azure and select the intended subscription:

```sh
az login
az account set --subscription "Azure for Students"
az account show --query '{name:name,state:state}' -o table
```

Confirm the account shows `Azure for Students` and `Enabled` before creating resources. The create script checks the subscription, regional CPU quota, and VM availability.

## Create the VM and install K3s

Find your current public IPv4 address using a trusted source. Set it as a single-address CIDR with a `/32` suffix. Do not use a private or documentation-range address:

```sh
export AZURE_SSH_SOURCE_CIDR="YOUR_PUBLIC_IPV4/32"
```

The default `Standard_D4as_v4` size is the one used for this deployment. To choose the smaller, less-tested size instead, set this before creating the VM:

```sh
export AZURE_VM_SIZE=Standard_B2as_v2
```

Create the dedicated resource group and VM. The exact confirmation value prevents an accidental deployment:

```sh
CONFIRM_AZURE_CREATE=rg-cassandra-k3s-lab make azure-create
```

The VM is billable while it runs. Install the pinned K3s version and create a local SSH tunnel:

```sh
make azure-install-k3s
make azure-connect
```

K3s is pinned to `v1.34.13+k3s1`. The API listens on the VM's loopback interface. `make azure-connect` forwards it to `127.0.0.1:16443` and writes a mode-`0600` kubeconfig to `~/.kube/cassandra-azure-k3s.yaml`. To use a different kubeconfig path, set `AZURE_KUBECONFIG_PATH` before `make azure-connect`.

Set the kubeconfig for the rest of the commands in this guide:

```sh
export KUBECONFIG="$HOME/.kube/cassandra-azure-k3s.yaml"
kubectl get nodes
```

The firewall allows SSH from the address used at creation. If that address changes, update the NSG rule after checking your new public IPv4:

```sh
export AZURE_SSH_SOURCE_CIDR="YOUR_NEW_PUBLIC_IPV4/32"
az network nsg rule update \
  --resource-group rg-cassandra-k3s-lab \
  --nsg-name cassandra-k3s-01-nsg \
  --name allow-ssh-from-operator \
  --source-address-prefixes "$AZURE_SSH_SOURCE_CIDR"
```

## Install Cassandra and monitoring

Install Helm 3 charts, the single Cassandra pod, Prometheus, Grafana, and Alertmanager:

```sh
HELM_BIN="$(brew --prefix helm@3)/bin/helm" make azure-bootstrap-single-vm
```

The bootstrap also installs the Cassandra metrics scrape configuration and the **Cassandra Lab** Grafana dashboard. In Grafana, open **Dashboards** and select **Cassandra Lab**. The request-rate panel is most useful while a workload is active; an idle lab may show only a small baseline.

The bootstrap creates a random Grafana password in a Kubernetes Secret. It does not put the password in the repository. Check that the services are ready:

```sh
kubectl get pods -A
kubectl get k8ssandracluster casslab -n cassandra-lab
kubectl get prometheusrule cassandra-lab-alerts -n monitoring
```

## Stream Cassandra status locally

With the Azure SSH tunnel active and `KUBECONFIG` set as above, start the local read-only status API. This runs on your computer, creates no Azure resources, and can be stopped with Ctrl-C:

```sh
CASSANDRA_STATUS_INTERVAL=1m make cassandra-status-api
```

The API binds only to `127.0.0.1:8081`. In another terminal, read the latest snapshot or stream an event at each poll:

```sh
curl http://127.0.0.1:8081/api/v1/cassandra/status
curl -N http://127.0.0.1:8081/api/v1/cassandra/events
```

The default interval is one minute. Choose `5s`, `10s`, `1m`, `2m`, `5m`, or `10m` with `CASSANDRA_STATUS_INTERVAL`. It reports only Cassandra cluster, datacenter, and pod status. Stop the API with Ctrl-C.

## Generate a bounded workload

This optional job writes to an isolated `cassandra_stress_single_vm` keyspace with replication factor 1. It generates writes for two minutes at no more than five per second, with a five-minute deadline as a fallback. It does not run a fault experiment. The generated test data remains after the job ends.

Start it only while you are watching the dashboard:

```sh
CONFIRM_AZURE_LOAD_TEST=single-vm make azure-run-load-test-single-vm
kubectl -n cassandra-lab logs -f job/cassandra-stress-single-vm
```

The job stops after two minutes. To stop it early, or remove the completed Job so you can run it again:

```sh
make azure-stop-load-test-single-vm
```

Deleting the Job does not delete its Cassandra keyspace or rows. The load target refuses to start while a Cassandra pod is unready, if the Azure K3s context is not active, or if a previous Job still exists.

## Open Grafana

Port-forward the Grafana service. This binds it to your local machine:

```sh
kubectl -n monitoring port-forward svc/monitoring-grafana 3000:80
```

Open `http://127.0.0.1:3000` and sign in as `admin`. Retrieve the generated password in another terminal:

```sh
kubectl -n monitoring get secret grafana-admin \
  -o jsonpath='{.data.admin-password}' |
  python3 -c 'import base64,sys; print(base64.b64decode(sys.stdin.read()).decode())'
```

Stop the port-forward with Ctrl-C when finished. To inspect Prometheus or Alertmanager, use these local-only port-forwards in separate terminals:

```sh
kubectl -n monitoring port-forward svc/monitoring-kube-prometheus-prometheus 9090:9090
kubectl -n monitoring port-forward svc/monitoring-kube-prometheus-alertmanager 9093:9093
```

## Optional Cassandra pod-failure drill

Chaos Mesh is not installed by default. Install it only when you plan to run the exercise:

```sh
HELM_BIN="$(brew --prefix helm@3)/bin/helm" make azure-install-chaos-single-vm
```

Installation does not start an experiment. The exercise takes the only Cassandra pod offline for up to 60 seconds. Run it only when you are ready for a database interruption:

```sh
CONFIRM_CHAOS=single-vm-pod-failure make azure-run-pod-failure-single-vm
```

The fault ends after 60 seconds. To stop it early:

```sh
make azure-stop-pod-failure-single-vm
```

## Stop and resume the lab

When you want to keep the VM and its data for another session, stop compute:

```sh
make azure-stop
```

This closes the SSH tunnel and deallocates the VM. The disk and static public IP remain billable. To resume later:

```sh
make azure-start
make azure-connect
export KUBECONFIG="$HOME/.kube/cassandra-azure-k3s.yaml"
kubectl get pods -A
```

If a local port-forward is still running in another terminal, stop it with Ctrl-C. The `azure-stop` target closes the K3s SSH tunnel.

## Delete the lab and stop its remaining charges

The disk and public IP continue to exist after VM deallocation. To remove the lab and its remaining Azure resources, run:

```sh
CONFIRM_AZURE_DELETE=rg-cassandra-k3s-lab make azure-destroy
az group wait --deleted --name rg-cassandra-k3s-lab
az group exists --name rg-cassandra-k3s-lab
```

The last command should print `false`. Resource group deletion is permanent and removes the VM, public IP, disk, and Cassandra data. It prevents future charges for those resources, but Azure may still bill usage that accrued before deletion. Do not run it if you need to preserve the lab for later.
