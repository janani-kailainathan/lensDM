#!/usr/bin/env bash
# Puts the current commit on the server. It stops at the first problem.
#   deploy.sh               test, back up, deploy, check, and undo if the check fails
#   deploy.sh rollback      go back to the version before
#   deploy.sh backup        make a backup now
#   deploy.sh restore-test  load the newest backup into a throwaway database here
#   deploy.sh logs          follow the program's log
source "$(dirname "$0")/lib.sh"
conf=${DEPLOY_DIR:-production}
[ -f "$conf/deploy.env" ] || die "deploy/$conf/deploy.env is missing; see deploy/README.md"
server=$(value "$conf/deploy.env" SERVER); [ -n "$server" ] || die "SERVER is empty in deploy.env"
api_host=$(value "$conf/deploy.env" API_HOST)
# On the server, every deploy has its own folder in ~/lensdm, with its settings.
# "current" and "previous" point to the last two that worked.

remote() { ssh -o BatchMode=yes -o ConnectTimeout=10 "$server" "$@"; }
rcompose() { remote "cd ~/lensdm/current/ && cd \"\$(pwd -P)\" && docker compose $*"; }

# start RELEASE: run it and see whether it answers from outside, through Cloudflare.
start() {
  local version=${1##*-} answer=
  remote "cd ~/lensdm/$1 && docker compose up -d --wait --remove-orphans" || return 1
  for _ in $(seq 1 30); do
    answer=$(curl -s -m 5 "https://$api_host/healthz" || true)
    [[ "$answer" == *'"status":"ok"'*"\"version\":\"$version\""* ]] && return 0
    sleep 1
  done
  echo "https://$api_host/healthz last answered: $answer"
  return 1
}

release_at() { remote "readlink ~/lensdm/$1 || true"; }

case "${1:-deploy}" in
rollback)
  old=$(release_at previous); now=$(release_at current)
  [ -n "$old" ] || die "there is no earlier version on the server"
  say "Going back to $old"
  start "$old" || die "$old does not answer; look at: deploy.sh logs"
  remote "cd ~/lensdm && ln -sfn $old current && ln -sfn $now previous"
  echo "$old is running. Database changes stay."
  exit ;;
backup) rcompose exec -T backup backup; exit ;;
logs) rcompose logs -f --tail 100 api; exit ;;
restore-test)
  image=lensdm-backup:restore; docker build -q -t "$image" backup >/dev/null
  restore_test "${RESTORE_NETWORK:-}" "$conf/backup.env" "$conf/backup.key" "$image"; exit ;;
deploy) ;;
*) sed -n '2,8p' "$0" | cut -c3-; exit 1 ;;
esac

version=$(git rev-parse --short HEAD)
say "1. Checking"
[ -z "$(git status --porcelain)" ] || die "commit your changes first"
[ "${ANY_BRANCH:-}" = yes ] || [ "$(git branch --show-current)" = master ] || die "switch to the master branch first"
for f in api.env backup.env certs/origin.pem certs/origin.key certs/cloudflare-ca.pem; do [ -s "$conf/$f" ] || die "deploy/$conf/$f is missing"; done
! grep -q CHANGE_ME "$conf"/*.env || die "some settings in deploy/$conf still say CHANGE_ME"
arch=$(remote docker version --format '{{.Server.Arch}}') || die "cannot reach Docker on $server"
echo "$version for $server ($arch)"

if [ "${SKIP_TESTS:-}" != yes ]; then
  say "2. Tests"; make -C .. test
  say "3. The same version on this Mac"; VERSION=$version ./local.sh up; VERSION=$version ./local.sh check
fi

release=$(date -u +%Y%m%d-%H%M%S)-$version
say "4. Copying to the server"
build "$version" "linux/$arch"
docker save "lensdm-api:$version" "lensdm-backup:$version" | gzip -1 | remote 'gunzip | docker load -q'
remote "mkdir -p ~/lensdm/$release && chmod 700 ~/lensdm"
rsync -a compose.yml Caddyfile caddy "$server:lensdm/$release/"
rsync -a --exclude deploy.env --exclude backup.key "$conf/" "$server:lensdm/$release/production/"
{
  grep -E '^(API_HOST|WEB_HOST|ADMIN_HOST)=' "$conf/deploy.env"
  printf 'PROJECT=lensdm\nVERSION=%s\nRELEASE=%s\nENV_DIR=./production\nCADDY_ENV=production\n' "$version" "$release"
} | remote "cat > ~/lensdm/$release/.env"

say "5. Backing up the database"
remote "docker run --rm --env-file ~/lensdm/$release/production/backup.env -v lensdm-deploy-backup:/work lensdm-backup:$version backup"

say "6. Starting $release"
old=$(release_at current)
if ! start "$release"; then
  remote "cd ~/lensdm/$release && docker compose logs --tail 30 api caddy" || true
  [ -n "$old" ] || die "$version did not work, and there is no earlier version"
  say "It did not work. Going back to $old"
  start "$old" || die "the old version does not answer either; look at: deploy.sh logs"
  remote "rm -rf ~/lensdm/$release"
  die "$version did not work, so $old is running again. Database changes stay."
fi
remote "cd ~/lensdm && ln -sfn $release current && { [ -z '$old' ] || ln -sfn '$old' previous; }"

# Remove everything except this release and the one before.
remote 'cd ~/lensdm && keep="$(readlink current) $(readlink previous || true)"
  for d in 2*-*-*; do case " $keep " in *" $d "*) ;; *) rm -rf "$d" ;; esac; done
  for i in lensdm-api lensdm-backup; do for v in $(docker images "$i" --format "{{.Tag}}"); do
    case "$keep " in *"-$v "*) ;; *) docker rmi "$i:$v" >/dev/null || true ;; esac; done; done'
say "Done: $version is live"
