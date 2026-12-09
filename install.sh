#!/usr/bin/env bash
# One-command install / update for Ubuntu:
#   curl -fsSL https://raw.githubusercontent.com/abdulaleemarshad1979/cctv-people-analytics/main/install.sh | sudo bash
# Installs Docker (if missing), fetches the code and model weights, and starts the app + MediaMTX.
# Re-run it any time to update. Env: INSTALL_DIR, REPO, WEIGHTS_TAG, SKIP_DEPS=1 (skip apt/docker, no root needed).
set -euo pipefail

REPO="${REPO:-abdulaleemarshad1979/cctv-people-analytics}"
DIR="${INSTALL_DIR:-/opt/cctv-people-analytics}"
WEIGHTS_TAG="${WEIGHTS_TAG:-weights-v1}"
say() { printf '\n==> %s\n' "$*"; }

if [ "${SKIP_DEPS:-0}" != 1 ]; then
  [ "$(id -u)" -eq 0 ] || { echo "Run as root: curl -fsSL <url> | sudo bash" >&2; exit 1; }
  say "Installing git, curl and Docker"
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -y
  apt-get install -y --no-install-recommends git curl ca-certificates
  if ! docker compose version >/dev/null 2>&1; then
    apt-get install -y docker.io docker-compose-v2 || { curl -fsSL https://get.docker.com | sh; }
    systemctl enable --now docker
  fi
fi

say "Fetching code into $DIR"
if [ -d "$DIR/.git" ]; then
  git -C "$DIR" pull --ff-only
else
  git clone --depth 1 "https://github.com/$REPO.git" "$DIR"
fi
cd "$DIR"

say "Fetching model weights (DM-Count, CSRNet)"
mkdir -p weights config
while read -r sum name; do
  if [ ! -f "weights/$name" ] || ! (cd weights && echo "$sum  $name" | sha256sum -c --quiet -); then
    curl -fL --retry 3 -o "weights/$name.part" "https://github.com/$REPO/releases/download/$WEIGHTS_TAG/$name"
    mv "weights/$name.part" "weights/$name"
  fi
done < weights.sha256
(cd weights && sha256sum -c --quiet ../weights.sha256)

say "Writing configuration"
if [ ! -f .env ]; then
  cp .env.example .env
  chmod 600 .env
fi
# The repo's default password is public: a missing / blank / admin123 password becomes a random one (the app refuses to start with it).
pw_now="$(sed -n 's/^LOGIN_PASSWORD=//p' .env | sed "s/[[:space:]]*#.*//; s/^'//; s/'\$//" | head -1)"
if [ -z "$pw_now" ] || [ "$pw_now" = admin123 ]; then
  pw="$(head -c 18 /dev/urandom | base64 | tr -d '/+=')"
  { grep -v '^LOGIN_PASSWORD=' .env || true; printf "LOGIN_PASSWORD='%s'\n" "$pw"; } > .env.new
  install -m 600 .env.new .env && rm -f .env.new config/.secret_key
  say "Generated a new dashboard password (shown at the end)"
fi
# MediaMTX's control API can read camera passwords: it gets its own random password (in .env for the app, in config/mediamtx.yml for MediaMTX).
grep -q '^MEDIAMTX_API_PASS=.' .env || { { grep -v '^MEDIAMTX_API_PASS=' .env || true; printf 'MEDIAMTX_API_PASS=%s\n' "$(head -c 24 /dev/urandom | base64 | tr -d '/+=')"; } > .env.new; install -m 600 .env.new .env; rm -f .env.new; }
api_pass="$(sed -n 's/^MEDIAMTX_API_PASS=//p' .env | head -1)"
# An untouched earlier copy (no camera paths in it) is replaced so it gets the API and WebRTC settings.
{ [ -f config/mediamtx.yml ] && grep -q 'source:' config/mediamtx.yml; } || cp mediamtx/mediamtx.example.yml config/mediamtx.yml
if grep -q '__API_PASSWORD__' config/mediamtx.yml; then
  sed -i "s/__API_PASSWORD__/$api_pass/" config/mediamtx.yml
elif ! grep -q 'user: analytics' config/mediamtx.yml; then   # an older file with camera paths in it: swap its open API rule for the password one
  python3 - "$api_pass" <<'PY'
import re, sys
p = "config/mediamtx.yml"
s = open(p).read()
rule = re.compile(r"  - user: any\n    ips: \[[^\]]*\]\n    permissions:\n      - action: api\n")
new = f'  - user: analytics\n    pass: "{sys.argv[1]}"\n    ips: []\n    permissions:\n      - action: api\n'
if not rule.search(s):
    sys.exit("config/mediamtx.yml has an API rule I do not recognise: add the analytics user by hand (see mediamtx/mediamtx.example.yml)")
open(p, "w").write(rule.sub(new, s, count=1))
PY
fi
chmod 600 config/mediamtx.yml   # holds the API and camera passwords
ips="$(hostname -I 2>/dev/null | awk '{$1=$1; gsub(" ", ","); print}')"
if [ -n "$ips" ]; then   # browsers need this server's address for live video (an older .env has no such line)
  if ! grep -q '^WEBRTC_HOSTS=' .env; then
    printf '\nWEBRTC_HOSTS=127.0.0.1,%s\n' "$ips" >> .env
  elif grep -q '^WEBRTC_HOSTS=127.0.0.1$' .env; then
    sed -i "s/^WEBRTC_HOSTS=.*/WEBRTC_HOSTS=127.0.0.1,$ips/" .env
  fi
fi
sed -i 's/^ACTIVE_CAMERA_COUNT=7\b/ACTIVE_CAMERA_COUNT=12/' .env   # an older .env still has the previous default of 7
[ -f config/nvrs.json ] || cp nvrs.example.json config/nvrs.json
chmod 600 config/nvrs.json
chown -R 1000:1000 config 2>/dev/null || true   # the app container runs as uid 1000

say "Building and starting (first build downloads PyTorch; this takes a few minutes)"
docker compose up -d --build
docker compose restart gateway   # nginx.conf is mounted: a changed file is only read on restart

port="$(sed -n 's/^WEB_PORT=\([0-9]*\).*/\1/p' .env | head -1)"
host="$(hostname -I 2>/dev/null | awk '{print $1}')"
say "Done"
echo "Dashboard: http://${host:-<server-ip>}:${port:-5000}"
echo "Login:     $(sed -n 's/^LOGIN_USER=\([^ #]*\).*/\1/p' .env) / $(sed -n "s/^LOGIN_PASSWORD=\(.*\)/\1/p" .env | tr -d "'")   (change it: sudo $DIR/scripts/set-password.sh; for https see README "HTTPS")"
echo
echo "Next: put your NVR details in $DIR/config/nvrs.json, then run:"
echo "  cd $DIR && python3 scripts/gen_mediamtx.py && docker compose restart mediamtx"
