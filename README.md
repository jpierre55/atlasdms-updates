# AtlasDMS updates

`feed.json` lists the signed AtlasDMS versions. Every AtlasDMS installation reads it once a day.
Each entry is signed offline with the publisher's key; an installation ignores any entry whose
signature does not verify. Do not edit entries by hand: use `license-signer release --feed feed.json`
(see `docs/operations/RELEASING.md` in the AtlasDMS repository).

`releases/<version>/compose.yaml` is the installation file of a version; its SHA-256 is part of the
signed entry, and installations refuse a file that does not match.

## Install AtlasDMS

Windows (Docker Desktop running), in PowerShell:

```
Invoke-WebRequest https://raw.githubusercontent.com/jpierre55/atlasdms-updates/main/install.ps1 -OutFile install.ps1
powershell -ExecutionPolicy Bypass -File .\install.ps1      (installs into C:\ProgramData\AtlasDMS)
```

Linux (Docker installed):

```
curl -fsSLO https://raw.githubusercontent.com/jpierre55/atlasdms-updates/main/install.sh
sudo bash install.sh
```

The installer takes the newest signed version, checks it with the publisher's public key, starts
AtlasDMS and prints the activation link. Updates then come from Administration → Mises à jour.
Sources: `infra/install` in the AtlasDMS repository (rebuilt with `node infra/install/build.mjs`).
