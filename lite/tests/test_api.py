import json
import threading
import unittest
from http.server import ThreadingHTTPServer
from urllib.error import HTTPError
from urllib.request import Request, urlopen

from api.app import (
    ApiHandler,
    parse_notification_interval,
    publish_periodic_status_notification,
)


class MemoryStore:
    def __init__(self):
        self.status = None
        self.notifications = []

    def get_status(self):
        return self.status

    def update_status(self, status, message):
        self.status = {
            "status": status,
            "message": message,
            "updated_at": "2026-01-01T00:00:00Z",
        }
        return self.status

    def create_notification(self, kind, message):
        notification = {
            "id": "example-id",
            "type": kind,
            "message": message,
            "created_at": "2026-01-01T00:00:00Z",
        }
        self.notifications.insert(0, notification)
        return notification

    def list_notifications(self):
        return self.notifications


class NotificationIntervalTests(unittest.TestCase):
    def test_default_is_one_minute(self):
        self.assertEqual(parse_notification_interval(None), ("1m", 60))

    def test_supported_intervals(self):
        for value, seconds in (
            ("5s", 5),
            ("10s", 10),
            ("1m", 60),
            ("2m", 120),
            ("5m", 300),
            ("10m", 600),
            ("15m", 900),
        ):
            with self.subTest(value=value):
                self.assertEqual(parse_notification_interval(value), (value, seconds))

    def test_rejects_unsupported_interval(self):
        with self.assertRaisesRegex(ValueError, "unsupported notification interval"):
            parse_notification_interval("30s")

    def test_periodic_notification_uses_current_status(self):
        store = MemoryStore()
        store.update_status("operational", "All systems ready")

        notification = publish_periodic_status_notification(store)

        self.assertEqual(notification["type"], "status-update")
        self.assertEqual(
            notification["message"],
            "Periodic status update: operational - All systems ready",
        )

    def test_periodic_notification_works_without_a_saved_status(self):
        notification = publish_periodic_status_notification(MemoryStore())

        self.assertEqual(notification["type"], "status-update")
        self.assertEqual(
            notification["message"],
            "Periodic status update: Cassandra lite is running",
        )


class ApiTests(unittest.TestCase):
    def setUp(self):
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), ApiHandler)
        self.server.daemon_threads = True
        self.server.status_store = MemoryStore()
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.base_url = f"http://127.0.0.1:{self.server.server_port}"

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=2)

    def request_json(self, method, path, payload=None):
        data = None if payload is None else json.dumps(payload).encode("utf-8")
        request = Request(
            self.base_url + path,
            data=data,
            method=method,
            headers={"Content-Type": "application/json"},
        )
        with urlopen(request, timeout=2) as response:
            return response.status, json.load(response)

    def test_status_can_be_updated_and_read(self):
        status, body = self.request_json(
            "PUT",
            "/api/v1/status",
            {"status": "operational", "message": "All systems ready"},
        )
        self.assertEqual(status, 200)
        self.assertEqual(body["status"]["status"], "operational")

        _, body = self.request_json("GET", "/api/v1/status")
        self.assertEqual(body["status"]["message"], "All systems ready")

    def test_notifications_can_be_created_and_consumed(self):
        status, body = self.request_json(
            "POST",
            "/api/v1/notifications",
            {"type": "info", "message": "Maintenance starts at 10:00"},
        )
        self.assertEqual(status, 201)
        self.assertEqual(body["notification"]["type"], "info")

        _, body = self.request_json("GET", "/api/v1/notifications")
        self.assertEqual(
            body["notifications"][0]["message"], "Maintenance starts at 10:00"
        )

    def test_invalid_status_payload_returns_400(self):
        request = Request(
            self.base_url + "/api/v1/status",
            data=b'{"status":""}',
            method="PUT",
            headers={"Content-Type": "application/json"},
        )
        with self.assertRaises(HTTPError) as error:
            urlopen(request, timeout=2)
        self.assertEqual(error.exception.code, 400)
        try:
            self.assertEqual(
                json.load(error.exception)["error"], "status must not be empty"
            )
        finally:
            error.exception.close()

    def test_unknown_route_returns_404(self):
        with self.assertRaises(HTTPError) as error:
            urlopen(self.base_url + "/unknown", timeout=2)
        self.assertEqual(error.exception.code, 404)
        error.exception.close()


if __name__ == "__main__":
    unittest.main()
