#!/bin/sh
# Makes a backup every day. cron is not used because it needs extra rights.
trap 'exit 0' TERM INT
: "${BACKUP_AT:=20:30}" # UTC; this is 02:00 in Sri Lanka
hour=${BACKUP_AT%:*} minute=${BACKUP_AT#*:}
pause() { sleep "$1" & wait $!; }

echo "a backup is made every day at $BACKUP_AT UTC"
while :; do
	now=$(date -u +%s)
	next=$((now - now % 86400 + ${hour#0} * 3600 + ${minute#0} * 60))
	[ "$next" -gt "$now" ] || next=$((next + 86400))
	pause $((next - now))
	for try in 1 2 3 4 5; do
		backup && break
		echo "backup failed (attempt $try of 5)" >&2
		[ "$try" = 5 ] || pause "${BACKUP_RETRY:-600}"
	done
done
