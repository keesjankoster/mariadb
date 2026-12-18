#!/usr/bin/env bash
# Dump every project database to ../backups as gzip, keep KEEP_DAYS days.
# Cron (as keesjankoster, who must be in the docker group):
#   15 3 * * * /home/keesjankoster/docker/compose/mariadb/scripts/backup.sh >> /home/keesjankoster/docker/compose/mariadb/backups/backup.log 2>&1
set -euo pipefail
cd "$(dirname "$0")/.."

KEEP_DAYS="${KEEP_DAYS:-14}"
STAMP="$(date +%Y-%m-%d_%H%M)"
mkdir -p backups

dbs=$(docker exec mariadb sh -c 'mariadb -uroot -p"$(cat /run/secrets/mariadb_root_password)" -N -e "SHOW DATABASES"' \
  | grep -Ev '^(information_schema|performance_schema|mysql|sys)$' || true)

for db in $dbs; do
  tmp="backups/.${db}.tmp"
  docker exec mariadb sh -c \
    "mariadb-dump -uroot -p\"\$(cat /run/secrets/mariadb_root_password)\" --single-transaction --routines --triggers --events \"$db\"" \
    | gzip > "$tmp"
  mv "$tmp" "backups/${db}_${STAMP}.sql.gz"
  echo "$(date -Is) backed up ${db}"
done

find backups -name '*.sql.gz' -mtime +"$KEEP_DAYS" -delete

# Off-site copy: these dumps only protect against mistakes, not a dead server.
# e.g. restic -r sftp:backup@otherhost:/srv/restic backup backups/
