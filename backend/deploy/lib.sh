# Shared by the scripts here. shellcheck shell=bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
say() { printf '\n\033[1m%s\033[0m\n' "$*"; }
die() { printf '\n\033[31mStopped: %s\033[0m\n' "$*" >&2; exit 1; }

# value FILE KEY: one setting from an env file, without running the file.
value() { sed -n "s/^$2=//p" "$1" | tail -1; }

# build VERSION [PLATFORM]
build() {
  local platform=(); [ -z "${2:-}" ] || platform=(--platform "$2")
  docker build -q ${platform[@]+"${platform[@]}"} --build-arg "VERSION=$1" -t "lensdm-api:$1" .. >/dev/null
  docker build -q ${platform[@]+"${platform[@]}"} -t "lensdm-backup:$1" backup >/dev/null
}

# restore_test NETWORK ENV_FILE KEY_FILE BACKUP_IMAGE: loads the newest copy into
# a throwaway database, kept in memory only, and looks inside.
restore_test() {
  local db="lensdm-restore-test-$$" net=() bucket
  [ -z "$1" ] || net=(--network "$1")
  bucket=$(value "$2" BACKUP_BUCKET)
  docker run -d --rm --name "$db" --tmpfs /var/lib/postgresql/data -e POSTGRES_PASSWORD=x pgvector/pgvector:pg16 >/dev/null
  # shellcheck disable=SC2064
  trap "docker rm -f '$db' >/dev/null 2>&1 || true" EXIT
  local name
  name=$(docker run --rm ${net[@]+"${net[@]}"} --env-file "$2" "$4" rclone lsf --include 'lensdm-*.dump.age' "store:$bucket" | sort | tail -1)
  [ -n "$name" ] || die "there is no backup in $bucket"
  for _ in $(seq 1 60); do docker exec "$db" pg_isready -q -h 127.0.0.1 -U postgres && break; sleep 0.5; done
  # The private key is only read on this Mac, and never written into the container.
  docker run --rm -i ${net[@]+"${net[@]}"} --env-file "$2" "$4" sh -c \
    'cat > /dev/shm/key && rclone cat "$1" | age --decrypt --identity /dev/shm/key' _ "store:$bucket/$name" < "$3" |
    docker exec -i "$db" pg_restore -U postgres -d postgres --no-owner --exit-on-error
  local rows
  rows=$(docker exec "$db" psql -U postgres -qAt -c "SELECT (SELECT count(*) FROM schema_migrations) || ' ' || (SELECT count(*) FROM accounts) || ' ' || (SELECT count(*) FROM messages)")
  docker rm -f "$db" >/dev/null; trap - EXIT
  read -r migrations accounts messages <<< "$rows"
  [ "${migrations:-0}" -gt 0 ] || die "the backup $name is empty"
  echo "restored $name: $migrations migrations, $accounts accounts, $messages messages"
}
