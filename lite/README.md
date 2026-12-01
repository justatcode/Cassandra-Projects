# Cassandra lite

This folder runs a single Cassandra node and a small REST API. It does not use
Kubernetes, monitoring, or the rest of the lab. Docker Engine and the Docker
Compose plugin are the only runtime requirements.

Start it from this folder:

```sh
docker compose up --build
```

Cassandra can take a minute or two to become healthy on the first start. The API
listens at `http://127.0.0.1:8080`. Docker keeps the database files in a named
volume and limits Cassandra to 1.5 GiB of memory. The API uses 128 MiB. The
Cassandra CQL port is not exposed on the host.

## API

Set the current status:

```sh
curl -X PUT http://127.0.0.1:8080/api/v1/status \
  -H 'Content-Type: application/json' \
  -d '{"status":"operational","message":"All systems ready"}'
```

Read it:

```sh
curl http://127.0.0.1:8080/api/v1/status
```

Create a notification:

```sh
curl -X POST http://127.0.0.1:8080/api/v1/notifications \
  -H 'Content-Type: application/json' \
  -d '{"type":"info","message":"Maintenance starts at 10:00"}'
```

Consume the latest notifications for the current UTC day:

```sh
curl http://127.0.0.1:8080/api/v1/notifications
```

The API returns up to 50 notifications, newest first. It accepts status values
up to 64 characters and messages up to 1,000 characters.

## Stop

Stop the services and keep the data:

```sh
docker compose down
```

Delete the Cassandra data volume too:

```sh
docker compose down -v
```

The API has no authentication. Docker publishes it only on the local loopback
address. Do not change that binding or expose it to an untrusted network without
adding authentication and transport security.

Run the API tests without Docker:

```sh
python3 -m unittest discover -s tests
```
