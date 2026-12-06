# AtlasDMS - installation from published images (Phase 6d, ADR-084), for Windows with Docker Desktop.
#
#   Invoke-WebRequest https://raw.githubusercontent.com/jpierre55/atlasdms-updates/main/install.ps1 -OutFile install.ps1
#   powershell -ExecutionPolicy Bypass -File .\install.ps1
#
# 1. checks Docker; 2. takes the newest version signed by the vendor (checked here, with the vendor's
# public key, inside the official node image); 3. downloads its compose.yaml and checks its fingerprint;
# 4. writes .env (no password: secrets are created by the stack itself); 5. starts AtlasDMS;
# 6. a new installation: creates the organization and prints the activation link.
# Existing data (volumes of the "atlasdms" project, e.g. an installation built from the code) is kept:
# its settings are taken from its .env and no new organization is created.
# Afterwards, updates come from Administration -> Mises a jour; no command is needed.
param(
  # Not C:\AtlasDMS: Windows folder names ignore case, so it is the same folder as a C:\atlasdms source copy.
  [string]$Dir = 'C:\ProgramData\AtlasDMS',
  [string]$FeedUrl = 'https://raw.githubusercontent.com/jpierre55/atlasdms-updates/main/feed.json',
  [string]$OldEnv = ''
)
$ErrorActionPreference = 'Stop'
$NodeImage = 'node:22-alpine'

function Say($t) { Write-Host ''; Write-Host "== $t" -ForegroundColor Cyan }
function Die($t) { Write-Host "atlas-install: $t" -ForegroundColor Red; exit 1 }
function Ask($q, $d) { $v = Read-Host "$q [$d]"; if ([string]::IsNullOrWhiteSpace($v)) { $d } else { $v.Trim() } }
function EnvGet($name, $file) {
  if (-not (Test-Path $file)) { return '' }
  $line = Get-Content $file | Where-Object { $_ -match "^$name=" } | Select-Object -Last 1
  if ($line) { return ($line -replace "^$name=", '').Trim('"') } else { return '' }
}
function WriteUtf8($path, $text) { [IO.File]::WriteAllText($path, $text, (New-Object Text.UTF8Encoding $false)) }
function Invoke-Docker { & docker @args; if ($LASTEXITCODE -ne 0) { Die "docker $($args -join ' ') failed" } }

# --- BEGIN embedded verifier (generated from infra/install/verify-release.mjs; do not edit) ---
$VerifyJs = @'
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
'@
# --- END embedded verifier ---
# --- BEGIN vendor public keys (generated from apps/api/src/core/licensing/public-keys.ts; do not edit) ---
$AtlasKeys = @'
{"lic-2026-cff8":"-----BEGIN PUBLIC KEY-----\nMCowBQYDK2VwAyEAgR5eJDG3aXHXYCUOGcTqpE/Q9leLiLc4usxp7bXeogk=\n-----END PUBLIC KEY-----\n"}
'@
# --- END vendor public keys ---

Say 'Docker'
if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { Die 'Docker Desktop is not installed (https://www.docker.com/products/docker-desktop/).' }
& docker compose version *> $null; if ($LASTEXITCODE -ne 0) { Die 'Docker Compose is missing.' }
& docker info *> $null; if ($LASTEXITCODE -ne 0) { Die 'Docker Desktop is not running. Start it and try again.' }

$existing = [bool](& docker volume ls -q --filter label=com.docker.compose.project=atlasdms)

if (Test-Path (Join-Path $Dir '.git')) { Die "$Dir is a copy of the source code (it has a .git folder). Install into another folder, for example: -Dir C:\ProgramData\AtlasDMS" }
New-Item -ItemType Directory -Force -Path $Dir | Out-Null
Set-Location $Dir

Say 'Version'
$work = Join-Path $env:TEMP ("atlas-install-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $work | Out-Null
try {
  Invoke-WebRequest -UseBasicParsing $FeedUrl -OutFile (Join-Path $work 'feed.json')
  WriteUtf8 (Join-Path $work 'verify.mjs') $VerifyJs
  WriteUtf8 (Join-Path $work 'keys.json') $AtlasKeys
  $chosen = & docker run --rm -v "${work}:/w:ro" $NodeImage node /w/verify.mjs /w/feed.json /w/keys.json
  if ($LASTEXITCODE -ne 0) { Die 'No version signed by the vendor could be found.' }
} finally { Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue }
$r = @{}
foreach ($l in $chosen) { if ($l -match '^(VERSION|API|WEB|UPDATER|COMPOSE_PATH|COMPOSE_SHA)=([A-Za-z0-9@:/._-]+)$') { $r[$Matches[1]] = $Matches[2] } }
if (-not $r.VERSION) { Die 'Unexpected answer from the verifier.' }
Write-Host "AtlasDMS $($r.VERSION) (signed by the vendor)"

Say 'Installation file'
$base = $FeedUrl.Substring(0, $FeedUrl.LastIndexOf('/'))
Invoke-WebRequest -UseBasicParsing "$base/$($r.COMPOSE_PATH)" -OutFile 'compose.yaml.new'
$sha = (Get-FileHash -Algorithm SHA256 'compose.yaml.new').Hash.ToLower()
if ($sha -ne $r.COMPOSE_SHA) { Remove-Item 'compose.yaml.new'; Die 'compose.yaml does not match the signed version.' }
Move-Item -Force 'compose.yaml.new' 'compose.yaml'

Say 'Settings'
$envFile = Join-Path $Dir '.env'
$lines = @()
if (Test-Path $envFile) {
  Write-Host "Keeping $envFile"
  $lines = Get-Content $envFile
} elseif ($existing) {
  Write-Host 'AtlasDMS data already exists on this computer (Docker volumes of the project "atlasdms").'
  if (-not $OldEnv) { $OldEnv = Ask "Path of that installation's .env file (to keep its settings)" 'C:\atlasdms\infra\docker\.env' }
  if (-not (Test-Path $OldEnv)) { Die "File not found: $OldEnv" }
  foreach ($k in 'ATLAS_HOSTNAME','ATLAS_HTTPS_PORT','ATLAS_BIND','ATLAS_ORG_SLUG','ATLAS_BACKUP_DIR','ATLAS_NAS_DIR','SMTP_HOST','SMTP_PORT','SMTP_SECURE','SMTP_USER','SMTP_PASSWORD','MAIL_FROM') {
    $v = EnvGet $k $OldEnv
    if ($v) { $lines += "$k=$v" }
  }
} else {
  $h = Ask 'Name or IP address people will type to reach AtlasDMS' 'localhost'
  $p = Ask 'HTTPS port' '8443'
  $s = Ask 'Short code of the organization (letters, digits, hyphens; cannot change later)' 'org'
  $lines = @("ATLAS_HOSTNAME=$h", "ATLAS_HTTPS_PORT=$p", 'ATLAS_BIND=0.0.0.0', "ATLAS_ORG_SLUG=$s")
}
# The version and images are set here and, later, by the update service.
$lines = @($lines | Where-Object { $_ -notmatch '^(ATLAS_VERSION|ATLAS_API_IMAGE|ATLAS_WEB_IMAGE|ATLAS_UPDATER_IMAGE|ATLAS_UPDATE_FEED_URL|COMPOSE_FILE|COMPOSE_PATH_SEPARATOR)=' })
$lines += "ATLAS_VERSION=$($r.VERSION)", "ATLAS_API_IMAGE=$($r.API)", "ATLAS_WEB_IMAGE=$($r.WEB)", "ATLAS_UPDATER_IMAGE=$($r.UPDATER)", "ATLAS_UPDATE_FEED_URL=$FeedUrl"
WriteUtf8 $envFile (($lines -join "`n") + "`n")

Say 'Start'
Invoke-Docker compose pull
Invoke-Docker compose up -d
$port = EnvGet 'ATLAS_HTTPS_PORT' $envFile; if (-not $port) { $port = '8443' }
$hostName = EnvGet 'ATLAS_HOSTNAME' $envFile; if (-not $hostName) { $hostName = 'localhost' }
$ready = $false
for ($i = 0; $i -lt 90; $i++) {
  & docker compose exec -T api node -e "fetch('http://127.0.0.1:3000/health/ready').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))" *> $null
  if ($LASTEXITCODE -eq 0) { $ready = $true; break }
  Start-Sleep -Seconds 5
}
if (-not $ready) { Die "AtlasDMS did not answer after 7 minutes. See: docker compose ps / docker compose logs api (in $Dir)" }

if (-not $existing) {
  Say 'Organization'
  $orgName = Ask 'Name of the organization' 'My organization'
  $adminEmail = Ask 'E-mail of the first administrator' 'admin@example.org'
  $adminName = Ask 'Name of the first administrator' 'Administrator'
  Invoke-Docker compose run --rm --no-deps api create-org --name $orgName --admin-email $adminEmail --admin-name $adminName --locale fr
  Write-Host 'Open the activation link above (it is shown once and expires in 3 days).'
}

Say 'Done'
Write-Host "AtlasDMS $($r.VERSION) runs at https://${hostName}:$port"
Write-Host 'Updates: Administration -> Mises a jour. Backups: Administration -> Sauvegardes. E-mail: Administration -> E-mail.'
