#!/bin/sh
# Makes one encrypted copy of the database and removes copies older than 30 days.
set -eu
set -o pipefail
: "${DATABASE_URL:?}" "${BACKUP_PUBLIC_KEY:?}" "${BACKUP_BUCKET:?}"
name="lensdm-$(date -u +%Y%m%dT%H%M%SZ).dump.age"
rm -f /work/*.dump.age
trap 'rm -f "/work/$name"' EXIT

pg_dump --format=custom --no-owner --no-privileges --dbname="$DATABASE_URL" | age --recipient "$BACKUP_PUBLIC_KEY" > "/work/$name"
rclone copyto "/work/$name" "store:$BACKUP_BUCKET/$name"
here=$(wc -c < "/work/$name")
there=$(rclone lsf --format s "store:$BACKUP_BUCKET/$name")
[ "$here" -eq "$there" ] || { echo "backup $name: $there of $here bytes arrived" >&2; exit 1; }
rclone delete --min-age 30d --include 'lensdm-*.dump.age' "store:$BACKUP_BUCKET"
echo "backup $name: $here bytes"
# Tells a watching service that it worked. It sends you an email when this stops.
[ -z "${BACKUP_PING_URL:-}" ] || wget -q -T 10 -O /dev/null "$BACKUP_PING_URL"
