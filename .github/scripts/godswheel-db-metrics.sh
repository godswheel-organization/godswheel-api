#!/usr/bin/env bash
set -euo pipefail

# This helper is installed root-owned and invoked by OCI Run Command via sudo.
# Keep the SQL fixed: do not accept caller-provided arguments or SQL.

if [[ $# -ne 0 ]]; then
  echo "This helper does not accept arguments" >&2
  exit 2
fi

exec /usr/bin/psql \
  -X \
  -v ON_ERROR_STOP=1 \
  -A \
  -F '|' \
  -t \
  -d godswheel_db <<'SQL'
\echo [POSTGRESQL_DATABASE]
SELECT
  current_setting('server_version') AS postgres_version,
  current_setting('max_connections') AS max_connections,
  (SELECT count(*) FROM pg_stat_activity) AS total_connections,
  (SELECT count(*) FROM pg_stat_activity
    WHERE backend_type = 'client backend'
    AND state = 'active') AS active_client_connections,
  (SELECT count(*) FROM pg_stat_activity
    WHERE backend_type = 'client backend'
    AND state = 'idle') AS idle_client_connections,
  pg_size_pretty(pg_database_size(current_database())) AS database_size;

\echo [DATABASE_ACTIVITY]
SELECT
  datname,
  numbackends AS current_connections,
  xact_commit AS committed_transactions,
  xact_rollback AS rolled_back_transactions,
  deadlocks,
  conflicts
FROM pg_stat_database
WHERE datname = current_database();
SQL
