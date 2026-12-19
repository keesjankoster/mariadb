#!/usr/bin/env bash
# Create a database + user for a project on the shared MariaDB, and optionally
# fill it from a backup.
#
# Usage:  ./new-project-db.sh [--import FILE] [--force] <project-name>
#
#   --import FILE  load a dump into the new database: .sql or .sql.gz, such as the
#                  files backup.sh writes or a mariadb-dump/mysqldump of one database
#   --force        allow --import into a database that already has tables
#                  (tables in the dump replace those with the same name)
#
# Examples:
#   ./new-project-db.sh laravel-demo
#   ./new-project-db.sh --import ../backups/laravel_demo_2026-12-01_0315.sql.gz laravel-demo
#
# Re-running it for an existing project rotates that user's password.
set -euo pipefail

usage() { echo "Usage: $0 [--import FILE] [--force] <project-name>" >&2; exit 1; }
die() { echo "Error: $*" >&2; exit 1; }

import="" force=false project=""
while [ $# -gt 0 ]; do
  case "$1" in
    --import) [ $# -ge 2 ] || usage; import="$2"; shift 2 ;;
    --import=*) import="${1#*=}"; shift ;;
    --force) force=true; shift ;;
    -h|--help) usage ;;
    -*) usage ;;
    *) [ -z "$project" ] || usage; project="$1"; shift ;;
  esac
done
[ -n "$project" ] || usage

name="${project//-/_}"
[[ "$name" =~ ^[a-z0-9_]{1,64}$ ]] || die "project name may only use lowercase letters, digits, - and _"

root_sql() { # root_sql [mariadb options...] < SQL
  docker exec -i mariadb sh -c 'mariadb -uroot -p"$(cat /run/secrets/mariadb_root_password)" "$@"' sh "$@"
}

# Check the dump before changing anything.
if [ -n "$import" ]; then
  [ -f "$import" ] && [ -r "$import" ] || die "can't read $import"
  case "$import" in
    *.sql.gz) cat_dump() { gzip -dc -- "$import"; }
              gzip -t -- "$import" || die "$import is not a valid gzip file" ;;
    *.sql)    cat_dump() { cat -- "$import"; } ;;
    *)        die "--import takes a .sql or .sql.gz file" ;;
  esac
  # A dump made with --databases or --all-databases switches database itself,
  # so it would write into the original database instead of this one.
  if grep -qiE '^[[:space:]]*(USE[[:space:]]|CREATE[[:space:]]+(DATABASE|SCHEMA)[[:space:]])' < <(cat_dump); then
    die "$import contains USE or CREATE DATABASE, so it would load into another database.
Dump a single database without --databases, or remove those lines first."
  fi

  tables=$(root_sql -N -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = '${name}'")
  if [ "${tables:-0}" -gt 0 ] && [ "$force" != true ]; then
    die "database ${name} already has ${tables} tables. Use --force to import into it anyway."
  fi
fi

pass="$(openssl rand -hex 24)"

root_sql <<SQL
CREATE DATABASE IF NOT EXISTS \`${name}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS '${name}'@'%' IDENTIFIED BY '${pass}';
ALTER USER '${name}'@'%' IDENTIFIED BY '${pass}';
GRANT ALL PRIVILEGES ON \`${name}\`.* TO '${name}'@'%';
SQL

if [ -n "$import" ]; then
  echo "Importing $import into ${name}..." >&2
  # Views, triggers and routines keep the DEFINER of the server they came from,
  # a user that doesn't exist here. Make the project user their definer instead.
  cat_dump \
    | sed -E "s/DEFINER=(\`[^\`]*\`|'[^']*'|[^ @]+)@(\`[^\`]*\`|'[^']*'|[^ *]+)/DEFINER=\`${name}\`@\`%\`/g" \
    | root_sql "$name"
  tables=$(root_sql -N -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = '${name}'")
  echo "Import done: ${name} has ${tables} tables." >&2
fi

cat <<EOF
Database ready. Put these in the project's .env:

DB_CONNECTION=mariadb
DB_HOST=mariadb
DB_PORT=3306
DB_DATABASE=${name}
DB_USERNAME=${name}
DB_PASSWORD=${pass}
EOF
