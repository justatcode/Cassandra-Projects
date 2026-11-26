#!/usr/bin/env python3
"""Serve read-only Cassandra status snapshots and periodic SSE events."""

from __future__ import annotations

import copy
import json
import os
import subprocess
import threading
import time
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any


SUPPORTED_INTERVALS = {
    "5s": 5,
    "10s": 10,
    "1m": 60,
    "2m": 120,
    "5m": 300,
    "10m": 600,
}
DEFAULT_INTERVAL = "1m"
DEFAULT_NAMESPACE = "cassandra-lab"
DEFAULT_CLUSTER = "casslab"
POD_SELECTOR = "app.kubernetes.io/name=cassandra"
ALLOWED_CONTEXTS = {
    os.environ.get("KIND_CONTEXT", "kind-cassandra-lab"),
    os.environ.get("AZURE_K3S_CONTEXT", "cassandra-azure-k3s"),
}


def parse_interval(value: str | None) -> tuple[str, int]:
    interval = (value or DEFAULT_INTERVAL).strip()
    try:
        return interval, SUPPORTED_INTERVALS[interval]
    except KeyError as exc:
        choices = ", ".join(SUPPORTED_INTERVALS)
        raise ValueError(
            f"unsupported interval {interval!r}; choose one of: {choices}"
        ) from exc


def parse_port(value: str | None) -> int:
    try:
        port = int(value or "8081")
    except ValueError as exc:
        raise ValueError("CASSANDRA_STATUS_PORT must be an integer") from exc
    if not 1 <= port <= 65535:
        raise ValueError("CASSANDRA_STATUS_PORT must be between 1 and 65535")
    return port


def run_kubectl_json(args: list[str], context: str) -> dict[str, Any]:
    try:
        result = subprocess.run(
            [
                "kubectl",
                "--context",
                context,
                "--request-timeout=5s",
                *args,
                "-o",
                "json",
            ],
            capture_output=True,
            check=False,
            text=True,
            timeout=7,
        )
    except FileNotFoundError as exc:
        raise RuntimeError("kubectl is not installed or is not on PATH") from exc
    except subprocess.TimeoutExpired as exc:
        raise RuntimeError("kubectl status query timed out") from exc

    if result.returncode:
        detail = result.stderr.strip().splitlines()
        message = detail[-1] if detail else "kubectl returned an error"
        raise RuntimeError(message[:300])
    try:
        value = json.loads(result.stdout)
    except json.JSONDecodeError as exc:
        raise RuntimeError("kubectl returned invalid JSON") from exc
    if not isinstance(value, dict):
        raise RuntimeError("kubectl returned an unexpected object")
    return value


def current_context() -> str:
    try:
        result = subprocess.run(
            ["kubectl", "config", "current-context"],
            capture_output=True,
            check=False,
            text=True,
            timeout=5,
        )
    except FileNotFoundError as exc:
        raise RuntimeError("kubectl is not installed or is not on PATH") from exc
    except subprocess.TimeoutExpired as exc:
        raise RuntimeError("kubectl context query timed out") from exc
    context = result.stdout.strip()
    if result.returncode or context not in ALLOWED_CONTEXTS:
        raise RuntimeError(
            "active Kubernetes context is not one of the Cassandra lab contexts"
        )
    return context


def condition_map(conditions: list[dict[str, Any]]) -> dict[str, dict[str, Any]]:
    return {
        condition.get("type", "Unknown"): condition
        for condition in conditions
        if isinstance(condition, dict)
    }


def pod_record(pod: dict[str, Any]) -> dict[str, Any]:
    metadata = pod.get("metadata", {})
    status = pod.get("status", {})
    conditions = condition_map(status.get("conditions", []))
    containers = status.get("containerStatuses", [])
    return {
        "name": metadata.get("name", "unknown"),
        "datacenter": metadata.get("labels", {}).get(
            "cassandra.datastax.com/datacenter"
        ),
        "node": pod.get("spec", {}).get("nodeName"),
        "phase": status.get("phase", "Unknown"),
        "ready": conditions.get("Ready", {}).get("status") == "True",
        "restarts": sum(
            container.get("restartCount", 0) for container in containers
        ),
    }


def datacenter_record(datacenter: dict[str, Any]) -> dict[str, Any]:
    metadata = datacenter.get("metadata", {})
    spec = datacenter.get("spec", {})
    status = datacenter.get("status", {})
    conditions = condition_map(status.get("conditions", []))

    def condition_status(name: str) -> bool | None:
        value = conditions.get(name, {}).get("status")
        if value == "True":
            return True
        if value == "False":
            return False
        return None

    return {
        "name": metadata.get("name", "unknown"),
        "desiredNodes": spec.get("size"),
        "operatorProgress": status.get("cassandraOperatorProgress"),
        "healthy": condition_status("Healthy"),
        "ready": condition_status("Ready"),
        "conditions": [
            {
                "type": condition.get("type"),
                "status": condition.get("status"),
                "reason": condition.get("reason"),
                "message": condition.get("message"),
            }
            for condition in status.get("conditions", [])
            if isinstance(condition, dict)
        ],
    }


def build_snapshot(
    cluster: dict[str, Any],
    datacenters: list[dict[str, Any]],
    pods: list[dict[str, Any]],
    context: str,
    interval: str,
) -> dict[str, Any]:
    metadata = cluster.get("metadata", {})
    spec = cluster.get("spec", {})
    cluster_status = cluster.get("status", {})
    cassandra_spec = spec.get("cassandra", {})
    desired_by_dc = {
        dc.get("metadata", {}).get("name", "unknown"): dc.get("size")
        for dc in cassandra_spec.get("datacenters", [])
    }
    pod_statuses = [pod_record(pod) for pod in pods]
    datacenter_statuses = [datacenter_record(dc) for dc in datacenters]
    desired_nodes = sum(
        size for size in desired_by_dc.values() if isinstance(size, int)
    )
    ready_nodes = sum(pod["ready"] for pod in pod_statuses)
    observed_nodes = len(pod_statuses)

    raw_error = cluster_status.get("error")
    operator_error = (
        None if raw_error in (None, "", "None") else str(raw_error)
    )
    cluster_conditions = condition_map(cluster_status.get("conditions", []))
    initialized_value = cluster_conditions.get("CassandraInitialized", {}).get(
        "status"
    )
    initialized = (
        True
        if initialized_value == "True"
        else False
        if initialized_value == "False"
        else None
    )

    issues: list[str] = []
    if desired_nodes <= 0:
        issues.append("desired Cassandra node count is unavailable")
    elif observed_nodes != desired_nodes or ready_nodes != desired_nodes:
        issues.append(
            f"{ready_nodes}/{desired_nodes} Cassandra nodes are ready"
        )
    if operator_error:
        issues.append(f"K8ssandra reports an error: {operator_error}")
    if initialized is False:
        issues.append("K8ssandra has not initialized Cassandra")
    if not datacenter_statuses:
        issues.append("no Cassandra datacenter status is available")
    for datacenter in datacenter_statuses:
        if datacenter["healthy"] is not True or datacenter["ready"] is not True:
            issues.append(
                f"datacenter {datacenter['name']} is not confirmed healthy and ready"
            )
        progress = datacenter["operatorProgress"]
        if progress and progress != "Ready":
            issues.append(
                f"datacenter {datacenter['name']} progress is {progress}"
            )

    return {
        "kind": "CassandraStatus",
        "observedAt": datetime.now(timezone.utc).isoformat(),
        "pollInterval": interval,
        "health": "healthy" if not issues else "degraded",
        "context": context,
        "cluster": {
            "name": metadata.get("name", DEFAULT_CLUSTER),
            "namespace": metadata.get("namespace", DEFAULT_NAMESPACE),
            "initialized": initialized,
            "operatorError": operator_error,
        },
        "nodes": {
            "desired": desired_nodes,
            "observed": observed_nodes,
            "ready": ready_nodes,
        },
        "datacenters": datacenter_statuses,
        "pods": pod_statuses,
        "issues": issues,
        "errors": [],
    }


def unavailable_snapshot(interval: str, error: str) -> dict[str, Any]:
    return {
        "kind": "CassandraStatus",
        "observedAt": datetime.now(timezone.utc).isoformat(),
        "pollInterval": interval,
        "health": "unknown",
        "cluster": {
            "name": os.environ.get("CASSANDRA_STATUS_CLUSTER", DEFAULT_CLUSTER),
            "namespace": os.environ.get(
                "CASSANDRA_STATUS_NAMESPACE", DEFAULT_NAMESPACE
            ),
        },
        "nodes": {"desired": None, "observed": None, "ready": None},
        "datacenters": [],
        "pods": [],
        "issues": [],
        "errors": [error],
    }


def collect_snapshot(interval: str) -> dict[str, Any]:
    namespace = os.environ.get("CASSANDRA_STATUS_NAMESPACE", DEFAULT_NAMESPACE)
    cluster_name = os.environ.get("CASSANDRA_STATUS_CLUSTER", DEFAULT_CLUSTER)
    context = current_context()
    cluster = run_kubectl_json(
        ["get", "k8ssandracluster", cluster_name, "-n", namespace], context
    )
    datacenters = run_kubectl_json(
        ["get", "cassandradatacenters", "-n", namespace], context
    ).get("items", [])
    pods = run_kubectl_json(
        ["get", "pods", "-n", namespace, "-l", POD_SELECTOR], context
    ).get("items", [])
    return build_snapshot(cluster, datacenters, pods, context, interval)


class StatusStore:
    def __init__(self, initial: dict[str, Any]):
        self._condition = threading.Condition()
        self._revision = 0
        self._snapshot = initial

    def publish(self, snapshot: dict[str, Any]) -> None:
        with self._condition:
            self._snapshot = snapshot
            self._revision += 1
            self._condition.notify_all()

    def read(self) -> tuple[int, dict[str, Any]]:
        with self._condition:
            return self._revision, copy.deepcopy(self._snapshot)

    def wait_for_change(
        self, revision: int, timeout: float
    ) -> tuple[int, dict[str, Any]]:
        with self._condition:
            self._condition.wait_for(
                lambda: self._revision > revision, timeout=timeout
            )
            return self._revision, copy.deepcopy(self._snapshot)


class StatusHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "CassandraStatusAPI/1.0"

    @property
    def store(self) -> StatusStore:
        return self.server.status_store  # type: ignore[attr-defined]

    def send_json(self, status: int, value: dict[str, Any]) -> None:
        body = json.dumps(value, separators=(",", ":")).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self) -> None:
        if self.path == "/healthz":
            revision, snapshot = self.store.read()
            self.send_json(
                200,
                {
                    "status": "ok",
                    "revision": revision,
                    "lastObservedAt": snapshot.get("observedAt"),
                },
            )
        elif self.path == "/api/v1/config":
            interval, seconds = parse_interval(
                os.environ.get("CASSANDRA_STATUS_INTERVAL")
            )
            self.send_json(
                200,
                {
                    "pollInterval": interval,
                    "pollIntervalSeconds": seconds,
                    "supportedPollIntervals": list(SUPPORTED_INTERVALS),
                },
            )
        elif self.path == "/api/v1/cassandra/status":
            _, snapshot = self.store.read()
            self.send_json(200, snapshot)
        elif self.path == "/api/v1/cassandra/events":
            self.stream_events()
        else:
            self.send_json(404, {"error": "not found"})

    def stream_events(self) -> None:
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Connection", "keep-alive")
        self.send_header("X-Accel-Buffering", "no")
        self.end_headers()

        revision = 0
        try:
            while True:
                next_revision, snapshot = self.store.wait_for_change(
                    revision, timeout=15
                )
                if next_revision == revision:
                    self.wfile.write(b": keepalive\n\n")
                else:
                    data = json.dumps(snapshot, separators=(",", ":"))
                    self.wfile.write(
                        f"id: {next_revision}\nevent: cassandra-status\n"
                        f"data: {data}\n\n".encode("utf-8")
                    )
                    revision = next_revision
                self.wfile.flush()
        except OSError:
            return

    def log_message(self, format_string: str, *args: Any) -> None:
        print(f"{self.client_address[0]} {format_string % args}")


def polling_loop(
    store: StatusStore,
    stop_event: threading.Event,
    interval_name: str,
    interval_seconds: int,
) -> None:
    while not stop_event.is_set():
        started = time.monotonic()
        try:
            snapshot = collect_snapshot(interval_name)
        except Exception as exc:
            snapshot = unavailable_snapshot(interval_name, str(exc))
        store.publish(snapshot)
        remaining = max(0, interval_seconds - (time.monotonic() - started))
        stop_event.wait(remaining)


def main() -> int:
    try:
        interval_name, interval_seconds = parse_interval(
            os.environ.get("CASSANDRA_STATUS_INTERVAL")
        )
        port = parse_port(os.environ.get("CASSANDRA_STATUS_PORT"))
    except ValueError as exc:
        print(f"Configuration error: {exc}")
        return 2

    initial = unavailable_snapshot(interval_name, "initial status poll pending")
    store = StatusStore(initial)
    stop_event = threading.Event()
    poller = threading.Thread(
        target=polling_loop,
        args=(store, stop_event, interval_name, interval_seconds),
        daemon=True,
        name="cassandra-status-poller",
    )
    try:
        server = ThreadingHTTPServer(("127.0.0.1", port), StatusHandler)
    except OSError as exc:
        print(f"Could not listen on 127.0.0.1:{port}: {exc}")
        return 1
    server.daemon_threads = True
    server.status_store = store  # type: ignore[attr-defined]
    poller.start()
    print(
        f"Cassandra status API listening at http://127.0.0.1:{port} "
        f"(poll interval {interval_name})"
    )
    print("Use Ctrl-C to stop the API.")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nStopping Cassandra status API.")
    finally:
        stop_event.set()
        server.server_close()
        poller.join(timeout=2)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
