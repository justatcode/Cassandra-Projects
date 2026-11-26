.PHONY: help check-tools cluster-up bootstrap install-chaos verify load-test stop-load-test grafana-password run-pod-failure stop-pod-failure cluster-down cassandra-status-api azure-create azure-start azure-install-k3s azure-connect azure-bootstrap-single-vm azure-run-load-test-single-vm azure-stop-load-test-single-vm azure-install-chaos-single-vm azure-run-pod-failure-single-vm azure-stop-pod-failure-single-vm azure-stop azure-destroy

help:
	@printf '%s\n' \
	  'make check-tools       Check required local commands' \
	  'make cluster-up       Create the local Kind cluster' \
	  'make bootstrap        Install Cassandra and monitoring' \
	  'make install-chaos    Install scoped Chaos Mesh (no experiment starts)' \
	  'make verify           Show local lab health' \
	  'make load-test        Start a bounded low-rate Cassandra workload' \
	  'make stop-load-test   Stop the local Cassandra workload' \
	  'make cassandra-status-api Run the local Cassandra status API' \
	  'make grafana-password Print the generated local Grafana password' \
	  'make run-pod-failure  Start the 60-second fault (requires CONFIRM_CHAOS=pod-failure)' \
	  'make stop-pod-failure Stop the fault experiment' \
	  'make cluster-down    Delete the local lab (requires CONFIRM_DELETE=cassandra-lab)' \
	  'make azure-create    Create a single-VM Azure lab (requires Azure confirmation and SSH CIDR)' \
	  'make azure-start     Start the Azure VM' \
	  'make azure-install-k3s Install pinned K3s on the Azure VM' \
	  'make azure-connect   Create a local SSH tunnel to the Azure K3s API' \
	  'make azure-bootstrap-single-vm Install the one-Cassandra-node Azure lab' \
	  'make azure-run-load-test-single-vm Run a bounded single-node Cassandra workload' \
	  'make azure-stop-load-test-single-vm Stop the Azure Cassandra workload' \
	  'make azure-install-chaos-single-vm Install scoped Chaos Mesh (no experiment starts)' \
	  'make azure-run-pod-failure-single-vm Start a 60-second one-pod fault with explicit confirmation' \
	  'make azure-stop-pod-failure-single-vm Stop the single-VM fault experiment' \
	  'make azure-stop      Deallocate the Azure VM, keeping its disks and IP' \
	  'make azure-destroy   Delete the Azure resource group and all its data with explicit confirmation'

check-tools:
	@./scripts/check-tools.sh

cluster-up:
	@./scripts/cluster-up.sh

bootstrap:
	@./scripts/bootstrap.sh

install-chaos:
	@./scripts/install-chaos-mesh.sh

verify:
	@./scripts/verify.sh

load-test:
	@./scripts/load-test.sh

stop-load-test:
	@./scripts/stop-load-test.sh

cassandra-status-api:
	@python3 ./scripts/cassandra_status_api.py

grafana-password:
	@./scripts/grafana-password.sh

run-pod-failure:
	@./scripts/run-pod-failure.sh

stop-pod-failure:
	@./scripts/stop-pod-failure.sh

cluster-down:
	@./scripts/cluster-down.sh

azure-create:
	@./scripts/azure-create-vm.sh

azure-start:
	@./scripts/azure-start-vm.sh

azure-install-k3s:
	@./scripts/azure-install-k3s.sh

azure-connect:
	@./scripts/azure-k3s-connect.sh start

azure-bootstrap-single-vm:
	@./scripts/bootstrap-single-vm.sh

azure-run-load-test-single-vm:
	@./scripts/run-single-vm-load-test.sh

azure-stop-load-test-single-vm:
	@./scripts/stop-single-vm-load-test.sh

azure-install-chaos-single-vm:
	@./scripts/install-chaos-single-vm.sh

azure-run-pod-failure-single-vm:
	@./scripts/run-single-vm-pod-failure.sh

azure-stop-pod-failure-single-vm:
	@./scripts/stop-single-vm-pod-failure.sh

azure-stop:
	@./scripts/azure-stop-vm.sh

azure-destroy:
	@./scripts/azure-destroy.sh
