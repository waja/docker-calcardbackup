#!/bin/bash
# shellcheck source=lib/calcardbackup-options.bashlib
OPTIONS_LIB="/opt/calcardbackup/lib/calcardbackup-options.bashlib"
if [[ ! -r "$OPTIONS_LIB" ]]; then
	OPTIONS_LIB="$(dirname "${BASH_SOURCE[0]}")/lib/calcardbackup-options.bashlib"
fi
if [[ ! -r "$OPTIONS_LIB" ]]; then
	echo "Cannot read calcardbackup options library: $OPTIONS_LIB" >&2
	exit 1
fi
source "$OPTIONS_LIB"

if [ "${MARIADB_SSL_SKIP:=false}" == "true" ]; then
	# The image provides a read-only-safe symlink from the MariaDB option-file
	# search path to this writable file on /backup.
	MARIADB_CLIENT_CNF="${MARIADB_CLIENT_CNF:-/backup/mariadb-client.cnf}"
	case "$MARIADB_CLIENT_CNF" in
	/backup/mariadb-client.cnf|/etc/my.cnf.d/mariadb-client.cnf) ;;
	*)
		echo "ERROR: MARIADB_CLIENT_CNF must be /backup/mariadb-client.cnf (or its /etc/my.cnf.d symlink)." >&2
		exit 1
		;;
	esac
	if ! mkdir -p /backup; then
		echo "ERROR: Cannot prepare /backup for MariaDB client configuration." >&2
		exit 1
	fi
	if ! cat >"$MARIADB_CLIENT_CNF" <<EOF
[client]
skip-ssl = true
EOF
	then
		echo "ERROR: Cannot write MariaDB client configuration: $MARIADB_CLIENT_CNF" >&2
		exit 1
	fi
	calcardbackup_enable_mysql_optionfiles
fi
BACKUP_CMD="/opt/calcardbackup/calcardbackup ${NC_DIR:=/nextcloud/} --output ${BACKUP_DIR:=/backup/} ${CALCARD_OPTS:=-i}"
BACKUP_LOG="${BACKUP_LOG:-/backup.log}"
CRONTAB_FILE="${CRONTAB_FILE:-/crontab.conf}"

case "$BACKUP_LOG" in
/*) ;;
*) BACKUP_LOG="$PWD/$BACKUP_LOG" ;;
esac
case "$CRONTAB_FILE" in
/*) ;;
*) CRONTAB_FILE="$PWD/$CRONTAB_FILE" ;;
esac

case "$BACKUP_LOG" in
*'#'*)
	echo "ERROR: BACKUP_LOG must not contain '#'."
	exit 1
	;;
esac

if ! mkdir -p "$(dirname "$BACKUP_LOG")" "$(dirname "$CRONTAB_FILE")"; then
	echo "ERROR: Cannot create log or crontab directory." >&2
	exit 1
fi
if ! : >>"$BACKUP_LOG"; then
	echo "ERROR: Cannot initialize BACKUP_LOG: $BACKUP_LOG" >&2
	exit 1
fi

BACKUP_LOG_CRON=$(printf "%s" "$BACKUP_LOG" | sed 's/%/\\%/g')
# Keep a private schedule snapshot for this container. CRONTAB_FILE remains
# available at its configured path for compatibility/inspection, but another
# container sharing that volume cannot change the schedule Supercronic reads.
if ! SCHEDULE_FILE=$(mktemp /tmp/calcardbackup-crontab.XXXXXX); then
	echo "ERROR: Cannot create a private Supercronic schedule in /tmp." >&2
	exit 1
fi
if ! printf "%s\\n" "${CRON_TIME:=5 4 * * *} ${BACKUP_CMD} >> ${BACKUP_LOG_CRON} 2>&1" >"$SCHEDULE_FILE"; then
	echo "ERROR: Cannot write private Supercronic schedule: $SCHEDULE_FILE" >&2
	exit 1
fi
if ! cp "$SCHEDULE_FILE" "$CRONTAB_FILE"; then
	echo "ERROR: Cannot create CRONTAB_FILE: $CRONTAB_FILE" >&2
	exit 1
fi
tail -F "$BACKUP_LOG" &

if [ -n "${INIT_BACKUP}" ]; then
	echo "=> Create a backup on the startup"
	if [ -n "${NC_HOST}" ]; then
		until nc -z "${NC_HOST}" "${NC_PORT:=443}"; do
			echo "waiting for Nextcloud webinterface ..."
			sleep 1
		done
	fi
	if [ -n "${DB_HOST}" ]; then
		until nc -z "${DB_HOST}" "${DB_PORT:=3306}"; do
			echo "waiting for database container ..."
			sleep 1
		done
	fi
	${BACKUP_CMD} >>"${BACKUP_LOG}" 2>&1
fi

echo "=> Running cron task manager"
exec supercronic "$SCHEDULE_FILE"
