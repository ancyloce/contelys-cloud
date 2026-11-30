# The image's entrypoint sources this file at the first start of the stand-in for PostgreSQL in the
# check of Identity's ticket 22. Identity's role owns Identity's database and is no superuser, and no
# other role connects to that database (ADR 0036). Its password is the one that the stand-in created.
psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" -v password="$(cat /run/postgres/identity-password)" <<'SQL'
CREATE ROLE identity LOGIN PASSWORD :'password';
CREATE DATABASE identity OWNER identity;
REVOKE CONNECT ON DATABASE identity FROM PUBLIC;
SQL
