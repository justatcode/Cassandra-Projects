.PHONY: help check-tools cluster-up bootstrap install-chaos verify load-test stop-load-test grafana-password run-pod-failure stop-pod-failure cluster-down

help:
	@printf '%s\n' \
	  'make check-tools       Check required local commands' \
	  'make cluster-up       Create the local Kind cluster' \
	  'make bootstrap        Install Cassandra and monitoring' \
	  'make install-chaos    Install scoped Chaos Mesh (no experiment starts)' \
	  'make verify           Show local lab health' \
	  'make load-test        Start a bounded low-rate Cassandra workload' \
	  'make stop-load-test   Stop the local Cassandra workload' \
	  'make grafana-password Print the generated local Grafana password' \
	  'make run-pod-failure  Start the 60-second fault (requires CONFIRM_CHAOS=pod-failure)' \
	  'make stop-pod-failure Stop the fault experiment' \
	  'make cluster-down    Delete the lab (requires CONFIRM_DELETE=cassandra-lab)'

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

grafana-password:
	@./scripts/grafana-password.sh

run-pod-failure:
	@./scripts/run-pod-failure.sh

stop-pod-failure:
	@./scripts/stop-pod-failure.sh

cluster-down:
	@./scripts/cluster-down.sh
