<!-- markdownlint-disable MD045 -->

# Docker-Calcardbackup

[![](https://images.microbadger.com/badges/version/waja/calcardbackup.svg)](https://hub.docker.com/r/waja/calcardbackup/)
[![](https://images.microbadger.com/badges/image/waja/calcardbackup.svg)](https://hub.docker.com/r/waja/calcardbackup/)
[![Build Status](https://travis-ci.org/Cyconet/docker-calcardbackup.svg?branch=development)](https://travis-ci.org/Cyconet/docker-calcardbackup)
[![Docker Build Status](https://img.shields.io/docker/build/waja/calcardbackup.svg)](https://hub.docker.com/r/waja/calcardbackup/)
[![GitHub tag](https://img.shields.io/github/tag/Cyconet/docker-calcardbackup.svg)](https://github.com/Cyconet/docker-calcardbackup/tags)
[![](https://img.shields.io/docker/pulls/waja/calcardbackup.svg)](https://hub.docker.com/r/waja/calcardbackup/)
[![](https://img.shields.io/docker/stars/waja/calcardbackup.svg)](https://hub.docker.com/r/waja/calcardbackup/)
[![](https://img.shields.io/docker/automated/waja/calcardbackup.svg)](https://hub.docker.com/r/waja/calcardbackup/)

## Usage

<!-- textlint-disable -->

```cmd
docker container run -d \
    --link mysql \
    --volume /path/to/my/backup/folder:/backup \
    --volume /path/to/my/nextcloud/config:/nextcloud/config \
    waja/calcardbackup
```

<!-- textlint-enable -->

## Running rootlessly as a dedicated user

The image uses [Supercronic](https://github.com/aptible/supercronic) to run
scheduled backups. It can therefore run as a dedicated, unprivileged user.

The selected UID/GID must have:

- Read access to the Nextcloud configuration mounted at `/nextcloud/config`.
- Write access to the host directory mounted at `/backup`.
- Access to the Nextcloud database, with at least the `SELECT` privilege.

For example, make the host backup directory writable by UID/GID `1000:1000`:

```sh
sudo chown 1000:1000 /path/to/my/backup/folder
```

With a read-only root filesystem, override the default log and crontab paths so
that both files are created on the writable `/backup` mount:

```cmd
docker container run -d \
    --user 1000:1000 \
    --read-only \
    --link mysql \
    --env BACKUP_LOG=/backup/backup.log \
    --env CRONTAB_FILE=/backup/crontab.conf \
    --volume /path/to/my/backup/folder:/backup \
    --volume /path/to/my/nextcloud/config:/nextcloud/config:ro \
    waja/calcardbackup
```

When `MARIADB_SSL_SKIP=true` is needed, add these options to the `docker run`
command above:

```cmd
--env MARIADB_SSL_SKIP=true \
--env MARIADB_CLIENT_CNF=/backup/mariadb-client.cnf
```

The default config path `/etc/my.cnf.d/mariadb-client.cnf` and MariaDB's
included `/etc/my.cnf.d/my.cnf` entry both resolve to the file on `/backup`. The
backup directory must therefore remain writable by the selected UID/GID.

## Docker compose

There is a
[`docker-compose-example.yml`](https://raw.githubusercontent.com/waja/docker-calcardbackup/development/docker-compose-example.yml)
and a
[`docker-compose-complex-example.yml`](https://raw.githubusercontent.com/waja/docker-calcardbackup/development/docker-compose-complex-example.yml)
available. Feel free to have a look if there is something you can use.

## Variables

```text
CRON_TIME         the interval of cron job to run mysqldump. `5 4 * * *` by default, which is every day at 04:05 (optional)
INIT_BACKUP       if set, create a backup when the container starts (optional)
BACKUP_DIR        location where the backup should be stored; defaults to `/backup/` (optional)
NC_DIR            location where Nextcloud config/config.php is searched for, defaults to `/nextcloud/` (optional)
NC_HOST           hostname Nextcloud webinterface running on (optional)
NC_PORT           port Nextcloud webinterface running on; defaults to `443` (optional)
DB_HOST           hostname database running on (optional)
DB_PORT           port database running on; defaults to `3306` (optional)
CALCARD_OPTS      options passed to calcardbackup (optional)
BACKUP_LOG        log file for startup and scheduled backups; defaults to `/backup.log` (optional)
CRONTAB_FILE      generated crontab file; defaults to `/crontab.conf` (optional)
MARIADB_SSL_SKIP  set to 'true' to prevent the MariaDB client from enforcing SSL
MARIADB_CLIENT_CNF
                  path to the MariaDB client option file when MARIADB_SSL_SKIP=true;
                  defaults to `/etc/my.cnf.d/mariadb-client.cnf`
```

Both `BACKUP_LOG` and `CRONTAB_FILE` may be absolute or relative paths. Relative
paths are resolved against the container's working directory. Parent directories
are created during startup; the paths must still be writable. For rootless
deployments with a read-only root filesystem, set both paths to the writable
backup mount. `BACKUP_LOG` must not contain `#`, because it is embedded in the
generated cron command.
