# GKE path

This repository currently deploys only to a local Kind cluster. It contains no GCP credentials, Terraform, `gcloud` commands, or cloud deployment target.

Before adding a GKE Standard overlay, review at least:

- Regional and zonal placement for Cassandra racks and Kubernetes nodes.
- Persistent disk type, volume binding, snapshots, and recovery procedures.
- Cassandra and monitoring resource requests/limits for the selected node pools.
- GKE identity and least-privilege access for any backup integration.
- Private networking and a credential-backed Alertmanager receiver.
- A dedicated test project and a separate review of any cloud-level failure experiments.

K8ssandra documents GKE Standard. Its GKE guide says Autopilot may work but has not been validated or tested. Do not run the local Kind manifests unchanged in GKE.

Reference: [K8ssandra GKE install guide](https://docs.k8ssandra.io/install/gke/).
