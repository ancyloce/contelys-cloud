#!/bin/sh
# Gives each role of /postgres/roles its password and a database that it owns and no other role
# reaches (ADR 0036). The one-shot postgres-roles of the single-VM evaluation profile runs it with
# PostgreSQL's own image at every start, so a deployable that a later set switches on gets its
# database too, and a second run changes nothing. It connects to the profile's server over TLS as the
# superuser, and verifies the server's certificate for the name postgres.
#
# No password is on a command line or in the environment: the superuser's reaches psql in a password
# file of this container's own, and psql reads each role's from its file.
set -eu

PGPASSFILE=$(mktemp)
trap 'rm -f "$PGPASSFILE"' EXIT
sed 's/[\\:]/\\&/g; s/^/postgres:5432:*:postgres:/' /postgres/superuser-password > "$PGPASSFILE"
export PGPASSFILE PGSSLMODE=verify-full PGSSLROOTCERT=/postgres/tls/ca.crt

for file in /postgres/roles/*; do
  [ -f "$file" ] || continue
  psql --host postgres --username postgres --dbname postgres --quiet -v ON_ERROR_STOP=1 \
    -v role="${file##*/}" -v file="$file" <<'SQL'
\set password `cat :'file'`
SELECT format('CREATE ROLE %I LOGIN', :'role') WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = :'role') \gexec
SELECT format('ALTER ROLE %I PASSWORD %L', :'role', :'password') \gexec
SELECT format('CREATE DATABASE %I OWNER %I', :'role', :'role') WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = :'role') \gexec
SELECT format('REVOKE CONNECT ON DATABASE %I FROM PUBLIC', :'role') \gexec
SQL
  echo "postgres-roles: the role ${file##*/} owns its database"
done
