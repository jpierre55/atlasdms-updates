#!/usr/bin/env bash
# AtlasDMS — installation from published images (Phase 6d, ADR-084), for a Linux server with Docker.
#
#   curl -fsSLO https://raw.githubusercontent.com/jpierre55/atlasdms-updates/main/install.sh
#   sudo bash install.sh
#
# 1. checks Docker; 2. takes the newest version signed by the vendor (checked here, with the vendor's
# public key, inside the official node image); 3. downloads its compose.yaml and checks its fingerprint;
# 4. writes .env (no password: secrets are created by the stack itself); 5. starts AtlasDMS;
# 6. a new installation: creates the organization and prints the activation link.
# Existing data (volumes of the "atlasdms" project, e.g. an installation built from the code) is kept:
# its settings are taken from its .env and no new organization is created.
# Afterwards, updates come from Administration → Mises à jour; no command is needed.
set -euo pipefail

FEED_URL="${ATLAS_FEED_URL:-https://raw.githubusercontent.com/jpierre55/atlasdms-updates/main/feed.json}"
DIR="${ATLAS_DIR:-/opt/atlasdms}"
OLD_ENV="${ATLAS_OLD_ENV:-}"
NODE_IMAGE="node:22-alpine"

say() { printf '\n== %s\n' "$*"; }
die() { printf 'atlas-install: %s\n' "$*" >&2; exit 1; }
ask() { # ask <variable> <question> <default>
  local v
  if [ -n "${!1:-}" ]; then return; fi
  read -r -p "$2 [$3]: " v </dev/tty || true
  printf -v "$1" '%s' "${v:-$3}"
}
envget() { { grep -E "^$1=" "$2" 2>/dev/null || true; } | tail -n1 | cut -d= -f2- | sed 's/^"\(.*\)"$/\1/'; }

# --- BEGIN embedded verifier (generated from infra/install/verify-release.mjs; do not edit) ---
VERIFY_JS=$(cat <<'JS'
// AtlasDMS installer (Phase 6d, ADR-084): picks the newest version of the update feed that the
// vendor's key signed and that carries its installation file. Runs in the official node image, on a
// work folder holding this file, the feed and the vendor's public keys:
//   docker run --rm -v <work>:/w node:22-alpine node /w/verify.mjs /w/feed.json /w/keys.json
// Prints lines (VERSION=..., API=...) for the installer, or exits 1 with a reason.
import { createPublicKey, verify } from 'node:crypto';
import { readFileSync } from 'node:fs';
const input = readFileSync(process.argv[2], 'utf8');
const keys = JSON.parse(readFileSync(process.argv[3], 'utf8'));
const SEMVER = /^(\d{1,4})\.(\d{1,4})\.(\d{1,5})$/;
const IMAGE = /^[a-z0-9.-]+(:\d+)?(\/[a-z0-9._-]+)+@sha256:[a-f0-9]{64}$/;
const PATH = /^(?!.*\.\.)[A-Za-z0-9._-]+(\/[A-Za-z0-9._-]+)*\.ya?ml$/;
const dec = (s) => JSON.parse(Buffer.from(s, 'base64url').toString('utf8'));
const ok = [];
for (const t of JSON.parse(input).releases ?? []) {
  try {
    const [h, b, sig] = String(t).split('.');
    const head = dec(h);
    if (head.alg !== 'EdDSA' || head.typ !== 'atlas-release' || !keys[head.kid]) continue;
    if (!verify(null, Buffer.from(`${h}.${b}`), createPublicKey(keys[head.kid]), Buffer.from(sig, 'base64url'))) continue;
    const p = dec(b);
    if (p.schema !== 1 || !SEMVER.test(p.version) || !IMAGE.test(p.images?.api ?? '') || !IMAGE.test(p.images?.web ?? '') || !IMAGE.test(p.images?.updater ?? '')) continue;
    if (!p.compose || !PATH.test(p.compose.path ?? '') || !/^[a-f0-9]{64}$/.test(p.compose.sha256 ?? '')) continue;
    if (p.customers) continue; // staged versions are not for new installations
    ok.push(p);
  } catch {
    /* not a valid entry */
  }
}
const n = (v) => SEMVER.exec(v).slice(1).map(Number);
ok.sort((x, y) => { const a = n(x.version), b = n(y.version); return b[0] - a[0] || b[1] - a[1] || b[2] - a[2]; });
const p = ok[0];
if (!p) { console.error('No signed version with an installation file in the update feed.'); process.exit(1); }
console.log(`VERSION=${p.version}\nAPI=${p.images.api}\nWEB=${p.images.web}\nUPDATER=${p.images.updater}\nCOMPOSE_PATH=${p.compose.path}\nCOMPOSE_SHA=${p.compose.sha256}`);
JS
)
# --- END embedded verifier ---
# --- BEGIN vendor public keys (generated from apps/api/src/core/licensing/public-keys.ts; do not edit) ---
ATLAS_KEYS='{"lic-2026-cff8":"-----BEGIN PUBLIC KEY-----\nMCowBQYDK2VwAyEAgR5eJDG3aXHXYCUOGcTqpE/Q9leLiLc4usxp7bXeogk=\n-----END PUBLIC KEY-----\n"}'
# --- END vendor public keys ---

say "Docker"
command -v docker >/dev/null || die "Docker is not installed (https://docs.docker.com/engine/install/)."
docker compose version >/dev/null 2>&1 || die "The Docker Compose plugin is missing (docker compose)."
docker info >/dev/null 2>&1 || die "Docker is not running, or this user cannot use it (try sudo)."
command -v curl >/dev/null || die "curl is missing."
command -v sha256sum >/dev/null || die "sha256sum is missing."

EXISTING=""
if docker volume ls -q --filter label=com.docker.compose.project=atlasdms | grep -q .; then EXISTING=1; fi

[ -e "$DIR/.git" ] && die "$DIR is a copy of the source code (it has a .git folder). Install into another folder (ATLAS_DIR=...)."
mkdir -p "$DIR"
cd "$DIR"
umask 077

say "Version"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
curl -fsSL "$FEED_URL" -o "$WORK/feed.json" || die "Cannot download the update feed ($FEED_URL)."
printf '%s\n' "$VERIFY_JS" > "$WORK/verify.mjs"
printf '%s' "$ATLAS_KEYS" > "$WORK/keys.json"
chmod 755 "$WORK"; chmod 644 "$WORK"/*
CHOSEN=$(docker run --rm -v "$WORK:/w:ro" "$NODE_IMAGE" node /w/verify.mjs /w/feed.json /w/keys.json) || die "No version signed by the vendor could be found."
eval "$(printf '%s\n' "$CHOSEN" | grep -E '^(VERSION|API|WEB|UPDATER|COMPOSE_PATH|COMPOSE_SHA)=[A-Za-z0-9@:/._-]+$')"
[ -n "${VERSION:-}" ] || die "Unexpected answer from the verifier."
echo "AtlasDMS $VERSION (signed by the vendor)"

say "Installation file"
BASE="${FEED_URL%/*}"
curl -fsSL "$BASE/$COMPOSE_PATH" -o compose.yaml.new || die "Cannot download compose.yaml."
[ "$(sha256sum compose.yaml.new | cut -d' ' -f1)" = "$COMPOSE_SHA" ] || { rm -f compose.yaml.new; die "compose.yaml does not match the signed version."; }
mv compose.yaml.new compose.yaml

say "Settings"
if [ -f .env ]; then
  echo "Keeping $DIR/.env"
elif [ -n "$EXISTING" ]; then
  echo "AtlasDMS data already exists on this machine (Docker volumes of the project \"atlasdms\")."
  ask OLD_ENV "Path of that installation's .env file (to keep its settings)" "/opt/atlasdms-src/infra/docker/.env"
  [ -f "$OLD_ENV" ] || die "File not found: $OLD_ENV"
  : > .env
  for k in ATLAS_HOSTNAME ATLAS_HTTPS_PORT ATLAS_BIND ATLAS_ORG_SLUG ATLAS_BACKUP_DIR ATLAS_NAS_DIR SMTP_HOST SMTP_PORT SMTP_SECURE SMTP_USER SMTP_PASSWORD MAIL_FROM; do
    v=$(envget "$k" "$OLD_ENV")
    if [ -n "$v" ]; then printf '%s=%s\n' "$k" "$v" >> .env; fi
  done
else
  ask ATLAS_HOSTNAME "Name or IP address people will type to reach AtlasDMS" "$(hostname -f 2>/dev/null || hostname)"
  ask ATLAS_HTTPS_PORT "HTTPS port" "443"
  ask ATLAS_ORG_SLUG "Short code of the organization (letters, digits, hyphens; cannot change later)" "org"
  printf 'ATLAS_HOSTNAME=%s\nATLAS_HTTPS_PORT=%s\nATLAS_BIND=0.0.0.0\nATLAS_ORG_SLUG=%s\n' "$ATLAS_HOSTNAME" "$ATLAS_HTTPS_PORT" "$ATLAS_ORG_SLUG" > .env
fi
# The version and images are set here and, later, by the update service.
tmp=$(mktemp)
grep -vE '^(ATLAS_VERSION|ATLAS_API_IMAGE|ATLAS_WEB_IMAGE|ATLAS_UPDATER_IMAGE|ATLAS_UPDATE_FEED_URL|COMPOSE_FILE|COMPOSE_PATH_SEPARATOR)=' .env > "$tmp" || true
printf 'ATLAS_VERSION=%s\nATLAS_API_IMAGE=%s\nATLAS_WEB_IMAGE=%s\nATLAS_UPDATER_IMAGE=%s\nATLAS_UPDATE_FEED_URL=%s\n' "$VERSION" "$API" "$WEB" "$UPDATER" "$FEED_URL" >> "$tmp"
mv "$tmp" .env
chmod 600 .env

say "Start"
docker compose pull
docker compose up -d
PORT=$(envget ATLAS_HTTPS_PORT .env); PORT=${PORT:-8443}
HOST=$(envget ATLAS_HOSTNAME .env); HOST=${HOST:-localhost}
for _ in $(seq 1 90); do
  if docker compose exec -T api node -e "fetch('http://127.0.0.1:3000/health/ready').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))" >/dev/null 2>&1; then READY=1; break; fi
  sleep 5
done
[ -n "${READY:-}" ] || die "AtlasDMS did not answer after 7 minutes. See: docker compose -f $DIR/compose.yaml ps / logs api"

if [ -z "$EXISTING" ]; then
  say "Organization"
  ask ORG_NAME "Name of the organization" "My organization"
  ask ADMIN_EMAIL "E-mail of the first administrator" "admin@example.org"
  ask ADMIN_NAME "Name of the first administrator" "Administrator"
  docker compose run --rm --no-deps api create-org --name "$ORG_NAME" --admin-email "$ADMIN_EMAIL" --admin-name "$ADMIN_NAME" --locale fr
  echo "Open the activation link above (it is shown once and expires in 3 days)."
fi

say "Done"
echo "AtlasDMS $VERSION runs at https://$HOST:$PORT"
echo "Updates: Administration → Mises à jour. Backups: Administration → Sauvegardes. E-mail: Administration → E-mail."
