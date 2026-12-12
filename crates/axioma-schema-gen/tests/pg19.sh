#!/usr/bin/env bash
# Run from the workspace root. Only the disposable container receives DDL.
set -euo pipefail

baseline=$(mktemp)
container=
cleanup() {
  rm -f "$baseline"
  if [[ -n "$container" ]]; then docker rm -fv "$container" >/dev/null 2>&1 || true; fi
}
trap cleanup EXIT
cargo run --locked --quiet -p axioma-schema-gen --example pg19_baseline > "$baseline"
container=$(docker run --network none --detach -e POSTGRES_HOST_AUTH_METHOD=trust postgres:19)
ready=
for _ in {1..60}; do
  if docker exec "$container" pg_isready -h 127.0.0.1 -U postgres >/dev/null 2>&1; then ready=1; break; fi
  if [[ "$(docker inspect -f '{{.State.Running}}' "$container" 2>/dev/null || true)" != "true" ]]; then break; fi
  sleep 1
done
if [[ -z "$ready" ]]; then
  echo "postgres:19 did not accept connections within 60 seconds" >&2
  docker logs "$container" >&2 || true
  exit 1
fi
{
  cat <<'SQL'
SET client_min_messages = warning;
SHOW server_version;
CREATE ROLE axioma_owner;
CREATE ROLE axioma_app;
CREATE ROLE axioma_ledger_guard;
CREATE ROLE axioma_runtime;
CREATE ROLE axioma_worker;
SQL
  for _ in 1 2; do
    cat crates/axioma-schema-gen/sql/pg19_prerequisites.sql "$baseline"
  done
  cat crates/axioma-schema-gen/tests/pg19_assertions.sql
} | docker exec -i "$container" psql -X -q -U postgres --set ON_ERROR_STOP=1
