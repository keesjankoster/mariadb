# MariaDB

The shared database server for one server. Each project gets its own database and its
own user, which can reach only that database. It's part of the
[docker-server](https://github.com/keesjankoster/docker-server) design, where you'll find
the rest: Traefik, server hardening and adding projects.

MariaDB isn't published on any host port. Containers reach it as host `mariadb` on the
internal `database` network, which has no internet access.

## What's here

| File | What it does |
|------|--------------|
| `docker-compose.yaml` | MariaDB 11.8 (LTS), with the root password from a secret file |
| `conf.d/custom.cnf` | utf8mb4, buffer pool size, max connections, slow query log |
| `scripts/new-project-db.sh` | Creates a database and user for a project, can import a backup into it, and prints the `.env` lines |
| `scripts/backup.sh` | Dumps every project database to `backups/` and keeps 14 days |

These stay on the server only and are git-ignored: `.env`, `secrets/`, `data/` (the
database files) and `backups/`.

## First start

You need Docker and the shared `database` network. The docker-server setup script
creates it. Then, as `keesjankoster`:

```bash
cd ~/docker/compose
git clone https://github.com/keesjankoster/mariadb.git
cd mariadb

mkdir -p secrets
openssl rand -hex 32 > secrets/mariadb_root_password
chmod 600 secrets/mariadb_root_password

docker compose up -d
```

Then add the nightly backup to your crontab (`crontab -e`):

```
15 3 * * * /home/keesjankoster/docker/compose/mariadb/scripts/backup.sh >> /home/keesjankoster/docker/compose/mariadb/backups/backup.log 2>&1
```

Set `innodb_buffer_pool_size` in `conf.d/custom.cnf` to suit the server: roughly 25–40%
of RAM when the apps run on the same server. Run `docker compose restart` after changing it.

If this repository is private, give the server read-only access with a deploy key.

## Adding a project

```bash
~/docker/compose/mariadb/scripts/new-project-db.sh my-project
```

It prints `DB_HOST`, `DB_DATABASE`, `DB_USERNAME`, `DB_PASSWORD` and so on. Paste them
into the project's `.env`. Dashes in the name become underscores (`my_project`). Running
it again for the same project gives that user a new password, so update the `.env` too.

The project's containers that use the database must join the `database` network.

### Starting from a backup

To move a project here from another server, or to restore one, add `--import`:

```bash
~/docker/compose/mariadb/scripts/new-project-db.sh --import laravel_demo_2026-12-01_0315.sql.gz laravel-demo
```

- It takes `.sql` and `.sql.gz` files: the dumps `backup.sh` makes, or a `mariadb-dump`
  or `mysqldump` of **one** database.
- It refuses a dump that contains `USE` or `CREATE DATABASE`, which you get from
  `--databases` or `--all-databases`. Such a dump would load into the database it came
  from, not the new one.
- It refuses to import into a database that already has tables. Add `--force` to do it
  anyway: tables in the dump then replace the ones with the same name, and other tables stay.
- Views, triggers and stored procedures get the project's user as their owner (`DEFINER`),
  because the user from the old server doesn't exist here.
- The import runs as root, so only import dumps you trust.
- If the import stops with an error, the database is left half-filled. Fix the dump, then
  run the command again with `--force`.

## Updating

```bash
cd ~/docker/compose/mariadb
git pull
docker compose up -d
```

The image is pinned to `mariadb:11.8`. Never update the version automatically. To move
to a new version, take a backup first, change the tag, then run `docker compose up -d`.
`MARIADB_AUTO_UPGRADE` upgrades the system tables on start. Every project on the server
uses the new version, so check they all support it.

## Backups and restores

`backup.sh` writes `backups/<database>_<date>.sql.gz` for every project database. Change
how long dumps are kept with `KEEP_DAYS`.

These dumps are on the same server, so they protect you against mistakes, not against
losing the server. Copy `backups/` somewhere else too, for example with restic.

Test a restore now and then, into a separate test database so the live one isn't touched:

```bash
scripts/new-project-db.sh --import backups/my_project_2026-01-01_0315.sql.gz my-project-restoretest
```

Remove the test database and its user afterwards:

```bash
docker exec -i mariadb sh -c 'mariadb -uroot -p"$(cat /run/secrets/mariadb_root_password)"' \
  <<< "DROP DATABASE my_project_restoretest; DROP USER 'my_project_restoretest'@'%';"
```

To restore a live database, stop the project's containers first, then run the same
command with the project's own name and `--force`. That gives the project's user a new
password, so update the project's `.env` too.

## Connecting as an admin

Don't publish port 3306. For a quick look, use the client inside the container:

```bash
docker exec -it mariadb sh -c 'mariadb -uroot -p"$(cat /run/secrets/mariadb_root_password)"'
```

For a desktop client, use an SSH tunnel to a container on the `database` network,
or put Adminer behind Traefik with a login and an IP allowlist.

## Troubleshooting

- **Logs:** `docker compose logs -f mariadb`
- **A slow project:** queries slower than 2 seconds go to the slow query log. Read it
  with `docker exec mariadb sh -c 'cat /var/lib/mysql/*-slow.log'`.
- **"Too many connections":** raise `max_connections` in `conf.d/custom.cnf`, or look
  for a project that doesn't close its connections.
