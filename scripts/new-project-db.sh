#!/usr/bin/env bash
# Create a database + user for a project on the shared MariaDB.
# Usage:  ./new-project-db.sh laravel-demo
# Re-running it for an existing project rotates that user's password.
set -euo pipefail

[ $# -eq 1 ] || { echo "Usage: $0 <project-name>" >&2; exit 1; }

name="${1//-/_}"
[[ "$name" =~ ^[a-z0-9_]{1,64}$ ]] || {
  echo "Project name may only use lowercase letters, digits, - and _" >&2; exit 1;
}
pass="$(openssl rand -hex 24)"

docker exec -i mariadb sh -c 'mariadb -uroot -p"$(cat /run/secrets/mariadb_root_password)"' <<SQL
CREATE DATABASE IF NOT EXISTS \`${name}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS '${name}'@'%' IDENTIFIED BY '${pass}';
ALTER USER '${name}'@'%' IDENTIFIED BY '${pass}';
GRANT ALL PRIVILEGES ON \`${name}\`.* TO '${name}'@'%';
SQL

cat <<EOF
Database ready. Put these in the project's .env:

DB_CONNECTION=mariadb
DB_HOST=mariadb
DB_PORT=3306
DB_DATABASE=${name}
DB_USERNAME=${name}
DB_PASSWORD=${pass}
EOF
