#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "${BACKEND_GUARD_INTEGRATION_OPT_IN:-}" == yes ]] || { echo 'Explicit disposable DB opt-in required' >&2; exit 2; }
command -v docker >/dev/null || { echo 'Docker required; real DB tests not executed' >&2; exit 2; }
export BACKEND_GUARD_ALLOW_DB_TESTS=yes
export BACKEND_GUARD_PG_URL="postgresql://${GUARD_PG_USER:-guard}:${GUARD_PG_PASSWORD:-guard_local_only}@127.0.0.1:${GUARD_PG_PORT:-55432}/${GUARD_PG_DB:-guard_test}"
export BACKEND_GUARD_MYSQL_URL="mysql://${GUARD_MYSQL_USER:-guard}:${GUARD_MYSQL_PASSWORD:-guard_local_only}@127.0.0.1:${GUARD_MYSQL_PORT:-53306}/${GUARD_MYSQL_DB:-guard_test}"
mkdir -p artifacts/real-db-v38
cleanup(){ docker compose -f infra/compose.integration.yml down -v --remove-orphans || true; }
trap cleanup EXIT
docker compose -f infra/compose.integration.yml up -d --wait
docker compose -f infra/compose.integration.yml exec -T postgres psql -U guard -d guard_test -v ON_ERROR_STOP=1 -c 'CREATE TABLE IF NOT EXISTS bga_v35 (id INT PRIMARY KEY, value INT NOT NULL)'
docker compose -f infra/compose.integration.yml exec -T mysql mysql -u "${GUARD_MYSQL_USER:-guard}" -p"${GUARD_MYSQL_PASSWORD:-guard_local_only}" "${GUARD_MYSQL_DB:-guard_test}" -e 'CREATE TABLE IF NOT EXISTS bga_v35 (id INT PRIMARY KEY, value INT NOT NULL) ENGINE=InnoDB'
set +e
node bin/backend-guard.mjs anomaly-scenarios --manifest examples/anomaly-postgres-v38.json --output artifacts/real-db-v38/postgres.json > artifacts/real-db-v38/postgres.log 2>&1
pg_status=$?
node bin/backend-guard.mjs anomaly-scenarios --manifest examples/anomaly-mysql-v38.json --output artifacts/real-db-v38/mysql.json > artifacts/real-db-v38/mysql.log 2>&1
my_status=$?
set -e
printf '{"postgres_exit":%d,"mysql_exit":%d,"real_db_executed":true}\n' "$pg_status" "$my_status" > artifacts/real-db-v38/run-status.json
[[ "$pg_status" == 0 && "$my_status" == 0 ]] || { echo 'Real DB scenario failures; inspect artifacts/real-db-v38' >&2; exit 1; }
if [[ "${BGA_CI_ATTESTATION_KEY:-}" != "" && "${GITHUB_RUN_ID:-}" != "" ]]; then
  node bin/evidence-gate-v38.mjs sign artifacts/real-db-v38/postgres.json artifacts/real-db-v38/postgres.attestation.json
  node bin/evidence-gate-v38.mjs sign artifacts/real-db-v38/mysql.json    artifacts/real-db-v38/mysql.attestation.json
fi
