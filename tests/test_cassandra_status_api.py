import json
import threading
import unittest
from http.server import ThreadingHTTPServer
from urllib.request import urlopen

from scripts.cassandra_status_api import (
    StatusHandler,
    StatusStore,
    build_snapshot,
    parse_interval,
)


def healthy_fixture():
    cluster = {
        "metadata": {"name": "casslab", "namespace": "cassandra-lab"},
        "spec": {
            "cassandra": {
                "datacenters": [{"metadata": {"name": "dc1"}, "size": 1}]
            }
        },
        "status": {
            "error": "None",
            "conditions": [{"type": "CassandraInitialized", "status": "True"}],
        },
    }
    datacenters = [
        {
            "metadata": {"name": "dc1"},
            "spec": {"size": 1},
            "status": {
                "cassandraOperatorProgress": "Ready",
                "conditions": [
                    {"type": "Healthy", "status": "True"},
                    {"type": "Ready", "status": "True"},
                ],
            },
        }
    ]
    pods = [
        {
            "metadata": {
                "name": "casslab-dc1-default-sts-0",
                "labels": {"cassandra.datastax.com/datacenter": "dc1"},
            },
            "spec": {"nodeName": "k3s-node"},
            "status": {
                "phase": "Running",
                "conditions": [{"type": "Ready", "status": "True"}],
                "containerStatuses": [
                    {"name": "cassandra", "ready": True, "restartCount": 0}
                ],
            },
        }
    ]
    return cluster, datacenters, pods


class ParseIntervalTests(unittest.TestCase):
    def test_default_is_one_minute(self):
        self.assertEqual(parse_interval(None), ("1m", 60))

    def test_supported_intervals(self):
        for value, seconds in (
            ("5s", 5),
            ("10s", 10),
            ("1m", 60),
            ("2m", 120),
            ("5m", 300),
            ("10m", 600),
        ):
            with self.subTest(value=value):
                self.assertEqual(parse_interval(value), (value, seconds))

    def test_rejects_unlisted_interval(self):
        with self.assertRaises(ValueError):
            parse_interval("30s")


class SnapshotTests(unittest.TestCase):
    def test_reports_healthy_single_node_cluster(self):
        cluster, datacenters, pods = healthy_fixture()

        snapshot = build_snapshot(
            cluster, datacenters, pods, "cassandra-azure-k3s", "1m"
        )

        self.assertEqual(snapshot["health"], "healthy")
        self.assertEqual(
            snapshot["nodes"], {"desired": 1, "observed": 1, "ready": 1}
        )
        self.assertEqual(snapshot["pods"][0]["name"], "casslab-dc1-default-sts-0")
        self.assertEqual(snapshot["issues"], [])

    def test_reports_degraded_when_a_node_is_not_ready(self):
        cluster, datacenters, pods = healthy_fixture()
        pods[0]["status"]["conditions"][0]["status"] = "False"

        snapshot = build_snapshot(
            cluster, datacenters, pods, "cassandra-azure-k3s", "1m"
        )

        self.assertEqual(snapshot["health"], "degraded")
        self.assertEqual(snapshot["nodes"]["ready"], 0)
        self.assertTrue(snapshot["issues"])

    def test_does_not_report_healthy_without_datacenter_conditions(self):
        cluster, datacenters, pods = healthy_fixture()
        datacenters[0]["status"]["conditions"] = []

        snapshot = build_snapshot(
            cluster, datacenters, pods, "cassandra-azure-k3s", "1m"
        )

        self.assertEqual(snapshot["health"], "degraded")
        self.assertTrue(snapshot["issues"])


class StatusApiTests(unittest.TestCase):
    def setUp(self):
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), StatusHandler)
        self.server.daemon_threads = True
        self.server.status_store = StatusStore(
            {"kind": "CassandraStatus", "health": "healthy"}
        )
        self.thread = threading.Thread(
            target=self.server.serve_forever, daemon=True
        )
        self.thread.start()

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=2)

    def test_status_endpoint_returns_latest_snapshot(self):
        url = f"http://127.0.0.1:{self.server.server_port}/api/v1/cassandra/status"

        with urlopen(url, timeout=2) as response:
            snapshot = json.load(response)

        self.assertEqual(snapshot["kind"], "CassandraStatus")
        self.assertEqual(snapshot["health"], "healthy")

    def test_events_endpoint_streams_new_snapshots(self):
        url = f"http://127.0.0.1:{self.server.server_port}/api/v1/cassandra/events"

        with urlopen(url, timeout=2) as response:
            self.assertEqual(
                response.headers["Content-Type"],
                "text/event-stream; charset=utf-8",
            )
            self.server.status_store.publish(
                {"kind": "CassandraStatus", "health": "degraded"}
            )
            self.assertEqual(response.readline(), b"id: 1\n")
            self.assertEqual(response.readline(), b"event: cassandra-status\n")
            data = response.readline().decode("utf-8")[6:].strip()
            self.assertEqual(json.loads(data)["health"], "degraded")


if __name__ == "__main__":
    unittest.main()
