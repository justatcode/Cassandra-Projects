# Scenario: one Cassandra pod becomes unavailable

## Goal

Practice confirming an alert, separating a pod-level symptom from a cluster-wide outage, and checking recovery. This exercise affects one Cassandra pod in the local Kind cluster for up to 60 seconds.

## Preconditions

- `make verify` shows all three Cassandra pods ready.
- `make install-chaos` completed successfully.
- The workload is producing requests. `make load-test` starts a separate client job that runs for up to 10 minutes. Stop it with `make stop-load-test`.
- The Cassandra `cassandra-lab` namespace is the only namespace annotated for Chaos Mesh injection.

Do not use this manifest against a shared or production cluster.

## Start the exercise

In one terminal, watch the Cassandra pods and events:

```sh
kubectl -n cassandra-lab get pods -w
```

In another terminal, start the single-pod, 60-second fault:

```sh
CONFIRM_CHAOS=pod-failure make run-pod-failure
```

The launcher requires exactly three Cassandra pods and waits for all of them to be Ready. It removes a prior completed experiment resource before creating a new one.

Open the Alertmanager service with port-forwarding if it is not already open:

```sh
kubectl -n monitoring port-forward svc/monitoring-kube-prometheus-alertmanager 9093:9093
```

## Responder checklist

1. Confirm the alert identifies a pod in `cassandra-lab`, not another namespace.
2. Check `kubectl -n cassandra-lab get pods -o wide` and recent events.
3. Check the Cassandra datacenter status with `kubectl -n cassandra-lab get cassandradatacenters`.
4. Check Cassandra membership from a ready pod with `nodetool status`; distinguish a temporarily unavailable node from a cluster-wide failure.
5. Check whether client requests failed or retried. A Kubernetes pod alert does not prove that the client saw a Cassandra exception.
6. Wait for the 60-second experiment to end, then confirm all three pods return to Ready and the alert clears.

## Expected result

Chaos Mesh marks one Cassandra pod unavailable for up to 60 seconds. Kubernetes and Cassandra readiness signals should change. The `CassandraNodeNotReady` alert should fire after its 30-second hold period if the pod remains unready long enough. If the alert does not fire, inspect Prometheus for the `kube_pod_status_ready` series and repeat only after restoring a healthy baseline.

The exercise may not produce a Cassandra driver timeout. That depends on request timing, workload, consistency level, replication, and driver retry behavior. Do not treat an alert as proof of a failed user request.

## Recovery

The configured duration ends the fault automatically. If you need to stop it early:

```sh
make stop-pod-failure
```

Confirm that all Cassandra pods are ready before starting another exercise. Do not delete StatefulSet pods by hand as a recovery action; the operator owns their lifecycle.
