#!/usr/bin/env bash
# The `local` environment: the production image and settings on this Mac.
#   local.sh up      build and start it
#   local.sh check   test it from outside, including a backup and a restore
#   local.sh down    stop it and erase its data
source "$(dirname "$0")/lib.sh"
version=${VERSION:-$(git rev-parse --short HEAD)}
compose() { docker compose -f compose.yml -f compose.local.yml --env-file local/.env "$@"; }

# Made-up settings that pass production's checks. Nothing outside accepts them.
settings() {
  mkdir -p local/certs
  if [ ! -f local/api.env ]; then
    local p8; p8=$(openssl ecparam -name prime256v1 -genkey -noout | openssl pkcs8 -topk8 -nocrypt | base64 | tr -d '\n')
    cat > local/api.env <<END
APP_ENV=production
DATABASE_URL=postgres://lensdm:lensdm@postgres:5432/lensdm_local?sslmode=disable
ENCRYPTION_KEY=$(openssl rand -base64 32)
IDENTIFIER_HASH_KEY=$(openssl rand -base64 32)
CLIENT_IP_HEADER=CF-Connecting-IP
APPLE_CLIENT_IDS=com.lensdm.app.local
GOOGLE_CLIENT_IDS=local.apps.googleusercontent.com
APPLE_TEAM_ID=LOCAL00000
APPLE_KEY_ID=LOCAL00000
APPLE_PRIVATE_KEY=$p8
APNS_KEY_ID=LOCAL00000
APNS_PRIVATE_KEY=$p8
ADMIN_PORT=8081
ADMIN_EMAILS=nobody@example.com
CF_ACCESS_URL=https://local.example
CF_ACCESS_AUDIENCE=local
WEBSITE_PORT=8082
WEBSITE_URL=https://www.localhost
APPLE_WEB_CLIENT_ID=com.lensdm.web.local
GOOGLE_WEB_CLIENT_ID=local-web.apps.googleusercontent.com
LEGAL_NAME=Local Test
LEGAL_ADDRESS=This Mac
CONTACT_EMAIL=nobody@example.com
DATA_LOCATION=this Mac
LEGAL_DATE=never
R2_ENDPOINT=http://storage.localhost:9100
R2_REGION=us-east-1
R2_USE_PATH_STYLE=true
R2_ACCESS_KEY_ID=lensdmlocal
R2_SECRET_ACCESS_KEY=lensdmlocalsecret
R2_MEDIA_BUCKET=lensdm-media-local
R2_CHAT_BUCKET=lensdm-chat-local
R2_VERIFICATION_BUCKET=lensdm-verification-local
R2_PUBLIC_BASE_URL=http://storage.localhost:9100/lensdm-media-local
GOMEMLIMIT=300MiB
END
    docker run --rm "lensdm-backup:$version" age-keygen > local/backup.key 2>/dev/null
    chmod 600 local/backup.key
    cat > local/backup.env <<END
DATABASE_URL=postgres://lensdm:lensdm@postgres:5432/lensdm_local?sslmode=disable
BACKUP_PUBLIC_KEY=$(sed -n 's/^# public key: //p' local/backup.key)
BACKUP_BUCKET=lensdm-backup-local
RCLONE_CONFIG_STORE_TYPE=s3
RCLONE_CONFIG_STORE_PROVIDER=Minio
RCLONE_CONFIG_STORE_ENDPOINT=http://storage:9100
RCLONE_CONFIG_STORE_ACCESS_KEY_ID=lensdmlocal
RCLONE_CONFIG_STORE_SECRET_ACCESS_KEY=lensdmlocalsecret
RCLONE_CONFIG_STORE_NO_CHECK_BUCKET=true
END
  fi
  cat > local/.env <<END
PROJECT=lensdm-local
VERSION=$version
ENV_DIR=./local
CADDY_ENV=local
API_HOST=api.localhost
WEB_HOST=www.localhost
ADMIN_HOST=admin.localhost
HTTPS_PORT=8443
END
}

get() { curl -sk -m 10 -o /dev/null -w '%{http_code}' --resolve "$1:8443:127.0.0.1" "https://$1:8443$2" "${@:3}" || true; }
expect() {
  local got; got=$(get "$3" "$4" "${@:5}")
  [ "$got" = "$2" ] || die "$1: https://$3:8443$4 answered $got, not $2"
  echo "ok  $1"
}

case "${1:-}" in
up)
  say "Building $version"
  build "$version"
  settings
  say "Starting"
  compose up -d --wait --remove-orphans api caddy backup || { compose logs --tail 30 api; die "local did not become healthy"; }
  echo "API https://api.localhost:8443  website https://www.localhost:8443"
  ;;
check)
  say "Checking local"
  running=$(curl -sk -m 10 --retry 5 --retry-all-errors --resolve api.localhost:8443:127.0.0.1 https://api.localhost:8443/healthz)
  [[ "$running" == *"\"version\":\"$version\""* ]] || die "running $running, not $version"
  echo "ok  version $version is running and reaches the database"
  expect "needs sign-in" 401 api.localhost /v1/me
  expect "live connections pass through" 401 api.localhost /v1/live --http1.1 -H 'Connection: Upgrade' -H 'Upgrade: websocket' -H 'Sec-WebSocket-Version: 13' -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ=='
  expect "no API docs in production" 404 api.localhost /docs
  expect "website" 200 www.localhost /report
  expect "privacy policy" 200 www.localhost /privacy
  expect "admin website refuses strangers" 403 admin.localhost /
  say "Backup and restore"
  compose exec -T backup backup
  restore_test lensdm-local_default local/backup.env local/backup.key "lensdm-backup:$version"
  ;;
down)
  compose down -v
  ;;
*) sed -n '2,6p' "$0" | cut -c3-; exit 1 ;;
esac
