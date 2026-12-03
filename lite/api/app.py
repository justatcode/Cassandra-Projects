#!/usr/bin/env python3
"""Small REST API for a current status and recent notifications."""

from __future__ import annotations

import json
import os
import sys
import threading
import time
import uuid
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit


KEYSPACE = "lite_app"
MAX_BODY_SIZE = 16_384
NOTIFICATION_LIMIT = 50
NOTIFICATION_TTL_SECONDS = 86_400
DEFAULT_NOTIFICATION_INTERVAL = "1m"
NOTIFICATION_INTERVALS = {
    "5s": 5,
    "10s": 10,
    "1m": 60,
    "2m": 120,
    "5m": 300,
    "10m": 600,
    "15m": 900,
}


def parse_notification_interval(value: str | None) -> tuple[str, int]:
    interval = (value or DEFAULT_NOTIFICATION_INTERVAL).strip()
    try:
        return interval, NOTIFICATION_INTERVALS[interval]
    except KeyError as exc:
        choices = ", ".join(NOTIFICATION_INTERVALS)
        raise ValueError(
            f"unsupported notification interval {interval!r}; "
            f"choose one of: {choices}"
        ) from exc


def timestamp_text(value: datetime) -> str:
    if value.tzinfo is None:
        value = value.replace(tzinfo=timezone.utc)
    return value.astimezone(timezone.utc).isoformat().replace("+00:00", "Z")


class CassandraStore:
    def __init__(self, host: str, port: int):
        from cassandra.cluster import Cluster

        self.cluster = None
        self.session = None
        last_error = None

        for attempt in range(30):
            cluster = Cluster([host], port=port, connect_timeout=5)
            try:
                session = cluster.connect()
                break
            except Exception as exc:
                last_error = exc
                cluster.shutdown()
                if attempt < 29:
                    time.sleep(2)
        else:
            raise RuntimeError("could not connect to Cassandra") from last_error

        try:
            session.execute(
                "CREATE KEYSPACE IF NOT EXISTS lite_app "
                "WITH replication = {'class': 'SimpleStrategy', "
                "'replication_factor': 1}"
            )
            session.set_keyspace(KEYSPACE)
            session.execute(
                "CREATE TABLE IF NOT EXISTS status_updates ("
                "id text PRIMARY KEY, status text, message text, "
                "updated_at timestamp)"
            )
            session.execute(
                "CREATE TABLE IF NOT EXISTS notifications ("
                "notification_day date, notification_id timeuuid, "
                "kind text, message text, created_at timestamp, "
                "PRIMARY KEY (notification_day, notification_id)) "
                "WITH CLUSTERING ORDER BY (notification_id DESC)"
            )
            self.status_query = session.prepare(
                "SELECT status, message, updated_at FROM status_updates "
                "WHERE id = ?"
            )
            self.update_status_query = session.prepare(
                "INSERT INTO status_updates "
                "(id, status, message, updated_at) VALUES (?, ?, ?, ?)"
            )
            self.insert_notification_query = session.prepare(
                "INSERT INTO notifications "
                "(notification_day, notification_id, kind, message, "
                f"created_at) VALUES (?, ?, ?, ?, ?) USING TTL "
                f"{NOTIFICATION_TTL_SECONDS}"
            )
            self.list_notifications_query = session.prepare(
                "SELECT notification_id, kind, message, created_at "
                "FROM notifications WHERE notification_day = ? LIMIT "
                f"{NOTIFICATION_LIMIT}"
            )
        except Exception:
            cluster.shutdown()
            raise
        self.cluster = cluster
        self.session = session

    def get_status(self) -> dict | None:
        row = self.session.execute(self.status_query, ("current",)).one()
        if row is None:
            return None
        return {
            "status": row.status,
            "message": row.message,
            "updated_at": timestamp_text(row.updated_at),
        }

    def update_status(self, status: str, message: str) -> dict:
        now = datetime.now(timezone.utc)
        self.session.execute(
            self.update_status_query, ("current", status, message, now)
        )
        return self.get_status()

    def create_notification(self, kind: str, message: str) -> dict:
        now = datetime.now(timezone.utc)
        notification_id = uuid.uuid1()
        self.session.execute(
            self.insert_notification_query,
            (now.date(), notification_id, kind, message, now),
        )
        return {
            "id": str(notification_id),
            "type": kind,
            "message": message,
            "created_at": timestamp_text(now),
        }

    def list_notifications(self) -> list[dict]:
        today = datetime.now(timezone.utc).date()
        rows = self.session.execute(self.list_notifications_query, (today,))
        return [
            {
                "id": str(row.notification_id),
                "type": row.kind,
                "message": row.message,
                "created_at": timestamp_text(row.created_at),
            }
            for row in rows
        ]

    def close(self) -> None:
        if self.cluster is not None:
            self.cluster.shutdown()


class ApiHandler(BaseHTTPRequestHandler):
    server: ThreadingHTTPServer

    def _send_json(self, status: int, payload: dict) -> None:
        body = json.dumps(payload, separators=(",", ":")).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def _read_json(self) -> dict:
        try:
            content_length = int(self.headers.get("Content-Length", "0"))
        except ValueError as exc:
            raise ValueError("invalid Content-Length") from exc
        if content_length < 1 or content_length > MAX_BODY_SIZE:
            raise ValueError(f"request body must be 1 to {MAX_BODY_SIZE} bytes")
        try:
            payload = json.loads(self.rfile.read(content_length))
        except (json.JSONDecodeError, UnicodeDecodeError) as exc:
            raise ValueError("request body must be valid JSON") from exc
        if not isinstance(payload, dict):
            raise ValueError("request body must be a JSON object")
        return payload

    @staticmethod
    def _text(payload: dict, field: str, max_length: int) -> str:
        value = payload.get(field)
        if not isinstance(value, str):
            raise ValueError(f"{field} must be a string")
        value = value.strip()
        if not value:
            raise ValueError(f"{field} must not be empty")
        if len(value) > max_length:
            raise ValueError(f"{field} must be at most {max_length} characters")
        return value

    def _database_response(self, operation) -> None:
        try:
            self._send_json(200, operation())
        except Exception as exc:
            print(f"database request failed: {exc}", file=sys.stderr)
            self._send_json(503, {"error": "database unavailable"})

    def do_GET(self) -> None:
        path = urlsplit(self.path).path
        if path == "/api/v1/status":
            self._database_response(
                lambda: {"status": self.server.status_store.get_status()}
            )
        elif path == "/api/v1/notifications":
            self._database_response(
                lambda: {
                    "notifications": self.server.status_store.list_notifications()
                }
            )
        else:
            self._send_json(404, {"error": "not found"})

    def do_PUT(self) -> None:
        if urlsplit(self.path).path != "/api/v1/status":
            self._send_json(404, {"error": "not found"})
            return
        try:
            payload = self._read_json()
            status = self._text(payload, "status", 64)
            message = payload.get("message", "")
            if not isinstance(message, str) or len(message) > 1000:
                raise ValueError("message must be a string of at most 1000 characters")
            message = message.strip()
        except ValueError as exc:
            self._send_json(400, {"error": str(exc)})
            return
        self._database_response(
            lambda: {
                "status": self.server.status_store.update_status(status, message)
            }
        )

    def do_POST(self) -> None:
        if urlsplit(self.path).path != "/api/v1/notifications":
            self._send_json(404, {"error": "not found"})
            return
        try:
            payload = self._read_json()
            kind = self._text(payload, "type", 64)
            message = self._text(payload, "message", 1000)
        except ValueError as exc:
            self._send_json(400, {"error": str(exc)})
            return
        try:
            notification = self.server.status_store.create_notification(
                kind, message
            )
            self._send_json(201, {"notification": notification})
        except Exception as exc:
            print(f"database request failed: {exc}", file=sys.stderr)
            self._send_json(503, {"error": "database unavailable"})

    def log_message(self, format: str, *args) -> None:
        print(f"{self.address_string()} - {format % args}", file=sys.stderr)


def publish_periodic_status_notification(store: CassandraStore) -> dict:
    status = store.get_status()
    if status is None:
        message = "Periodic status update: Cassandra lite is running"
    else:
        message = f"Periodic status update: {status['status']}"
        if status["message"]:
            message += f" - {status['message']}"
    return store.create_notification("status-update", message)


def run_notification_scheduler(
    store: CassandraStore, interval_seconds: int, stop_event: threading.Event
) -> None:
    while not stop_event.wait(interval_seconds):
        try:
            publish_periodic_status_notification(store)
        except Exception as exc:
            print(f"scheduled status notification failed: {exc}", file=sys.stderr)


def main() -> None:
    host = os.environ.get("CASSANDRA_HOST", "127.0.0.1")
    cassandra_port = int(os.environ.get("CASSANDRA_PORT", "9042"))
    api_port = int(os.environ.get("API_PORT", "8080"))
    interval, interval_seconds = parse_notification_interval(
        os.environ.get("NOTIFICATION_INTERVAL")
    )
    store = CassandraStore(host, cassandra_port)
    server = ThreadingHTTPServer(("0.0.0.0", api_port), ApiHandler)
    server.daemon_threads = True
    server.status_store = store
    stop_scheduler = threading.Event()
    scheduler = threading.Thread(
        target=run_notification_scheduler,
        args=(store, interval_seconds, stop_scheduler),
        daemon=True,
    )
    scheduler.start()
    print(
        f"REST API listening on port {api_port}; "
        f"status notifications every {interval}",
        flush=True,
    )
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        stop_scheduler.set()
        scheduler.join(timeout=2)
        server.server_close()
        store.close()


if __name__ == "__main__":
    main()
