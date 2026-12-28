#!/usr/bin/env bash
set -euo pipefail

image_ref="${1:?Usage: $0 IMAGE}"
suffix="rootless-test-$$"
container_one="calcardbackup-$suffix-one"
container_two="calcardbackup-$suffix-two"
tmp_dir="$(mktemp -d)"
backup_dir="$tmp_dir/backup"

mkdir -p "$backup_dir"
chmod 0755 "$backup_dir"
sudo chown 1000:1000 "$backup_dir"

cleanup() {
	docker rm --force "$container_one" "$container_two" >/dev/null 2>&1 || true
	sudo rm -rf "$tmp_dir"
}
trap cleanup EXIT

fail() {
	printf 'ERROR: %s\n' "$1" >&2
	docker logs "$container_one" >&2 2>/dev/null || true
	docker logs "$container_two" >&2 2>/dev/null || true
	exit 1
}

run_instance() {
	local name="$1"
	local schedule="$2"
	docker run --detach \
		--name "$name" \
		--user 1000:1000 \
		--read-only \
		--tmpfs /tmp:rw,mode=1777 \
		--env MARIADB_SSL_SKIP=true \
		--env MARIADB_CLIENT_CNF=/backup/mariadb-client.cnf \
		--env BACKUP_LOG=/backup/backup.log \
		--env CRONTAB_FILE=/backup/crontab.conf \
		--env "CRON_TIME=$schedule" \
		--mount "type=bind,source=$backup_dir,target=/backup" \
		"$image_ref" >/dev/null
}

run_instance "$container_one" '0 0 1 1 *'
run_instance "$container_two" '0 0 2 1 *'

# Both instances share the same writable backup volume and CRONTAB_FILE.
# Supercronic must nevertheless read a private schedule snapshot per instance.
for ((attempt = 0; attempt < 30; attempt++)); do
	one_running="$(docker inspect --format '{{.State.Running}}' "$container_one" 2>/dev/null || true)"
	two_running="$(docker inspect --format '{{.State.Running}}' "$container_two" 2>/dev/null || true)"
	[[ "$one_running" == true && "$two_running" == true ]] || fail "a container exited before startup completed"
	one_schedule="$(docker exec "$container_one" sh -c 'tr "\\000" "\\n" </proc/1/cmdline | tail -n 1' 2>/dev/null || true)"
	two_schedule="$(docker exec "$container_two" sh -c 'tr "\\000" "\\n" </proc/1/cmdline | tail -n 1' 2>/dev/null || true)"
	if [[ -n "$one_schedule" && -n "$two_schedule" && -f "$backup_dir/backup.log" && -f "$backup_dir/mariadb-client.cnf" ]]; then
		break
	fi
	sleep 1
done

[[ -f "$backup_dir/backup.log" ]] || fail "BACKUP_LOG was not created on /backup"
[[ -f "$backup_dir/crontab.conf" ]] || fail "CRONTAB_FILE was not created on /backup"
[[ -f "$backup_dir/mariadb-client.cnf" ]] || fail "MariaDB client configuration was not written to /backup"

one_schedule="$(docker exec "$container_one" sh -c 'tr "\\000" "\\n" </proc/1/cmdline | tail -n 1')"
two_schedule="$(docker exec "$container_two" sh -c 'tr "\\000" "\\n" </proc/1/cmdline | tail -n 1')"
[[ "$one_schedule" != "$two_schedule" ]] || fail "both containers use the same private schedule file"
docker exec "$container_one" grep -Fq '0 0 1 1 *' "$one_schedule" || fail "first container did not retain its own schedule"
docker exec "$container_two" grep -Fq '0 0 2 1 *' "$two_schedule" || fail "second container did not retain its own schedule"

grep -Fxq '[client]' "$backup_dir/mariadb-client.cnf" || fail "MariaDB client config is missing [client]"
grep -Fxq 'skip-ssl = true' "$backup_dir/mariadb-client.cnf" || fail "MariaDB client config is missing skip-ssl"

identity="$(docker exec "$container_one" sh -c 'printf "%s:%s" "$(id -u)" "$(id -g)"')"
[[ "$identity" == "1000:1000" ]] || fail "container is running as $identity instead of 1000:1000"
docker exec "$container_one" sh -c 'test -w /backup/backup.log' || fail "unprivileged user cannot write to /backup"

default_cnf_target="$(docker exec "$container_one" readlink /etc/my.cnf.d/mariadb-client.cnf)"
[[ "$default_cnf_target" == "/backup/mariadb-client.cnf" ]] || fail "MariaDB option-file link points to $default_cnf_target"
included_cnf_target="$(docker exec "$container_one" readlink /etc/my.cnf.d/my.cnf)"
[[ "$included_cnf_target" == "/etc/my.cnf.d/mariadb-client.cnf" ]] || fail "MariaDB option-file include points to $included_cnf_target"

db_client="$(docker exec "$container_one" sh -c 'command -v mariadb || command -v mysql')" || fail "no MariaDB/MySQL client executable found"
defaults_output="$(docker exec "$container_one" bash -c 'client="$1"; "$client" --defaults-extra-file=<(printf "%s\n" "[client]" "user = rootless-test" "password = placeholder") --print-defaults' _ "$db_client")"
grep -Fq -- '--skip-ssl' <<<"$defaults_output" || fail "MariaDB client did not load skip-ssl from its option-file chain"

pid1_comm="$(docker exec "$container_one" cat /proc/1/comm)"
[[ "$pid1_comm" == supercronic ]] || fail "PID 1 is '$pid1_comm', not supercronic"
if docker exec --user 0 "$container_one" sh -c 'touch /etc/rootless-test-write' >/dev/null 2>&1; then
	fail "container root filesystem is writable despite --read-only"
fi

# Verify that invalid MariaDB configuration paths and unwritable log paths fail
# immediately with actionable diagnostics.
if output="$(docker run --rm --user 1000:1000 --read-only --tmpfs /tmp:rw,mode=1777 \
	--env MARIADB_SSL_SKIP=true --env MARIADB_CLIENT_CNF=/backup/unsupported.cnf \
	--mount "type=bind,source=$backup_dir,target=/backup" "$image_ref" 2>&1)"; then
	fail "unsupported MARIADB_CLIENT_CNF path unexpectedly succeeded"
fi
grep -Fq 'MARIADB_CLIENT_CNF must be /backup/mariadb-client.cnf' <<<"$output" ||
	fail "unsupported MARIADB_CLIENT_CNF path did not produce an actionable error"

if output="$(docker run --rm --user 1000:1000 --read-only --tmpfs /tmp:rw,mode=1777 \
	--env BACKUP_LOG=/rootless-test/backup.log "$image_ref" 2>&1)"; then
	fail "unwritable BACKUP_LOG unexpectedly succeeded"
fi
grep -Fq 'Cannot create log or crontab directory' <<<"$output" ||
	fail "unwritable BACKUP_LOG did not produce an actionable error"

printf 'Rootless/read-only integration test passed for %s\n' "$image_ref"
