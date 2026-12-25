# Copies the database to a private bucket, encrypted. The server has only the
# public key, so nobody who breaks into it can read the copies.
FROM alpine:3.22
RUN apk add --no-cache postgresql16-client age rclone
COPY backup.sh /usr/local/bin/backup
COPY nightly.sh /usr/local/bin/nightly
RUN chmod +x /usr/local/bin/backup /usr/local/bin/nightly && mkdir /work && mkdir -p /root/.config/rclone && touch /root/.config/rclone/rclone.conf
CMD ["nightly"]
