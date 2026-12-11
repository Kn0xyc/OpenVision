# OpenVision on Windows — AltStore Classic (no Mac)

This guide builds an **unsigned ARM64 IPA** with GitHub Actions (`xcode-27`) and installs it on an iPhone with **AltStore Classic**. No Mac, no jailbreak, and **no Apple/ChatGPT secrets in CI**.

## What this does / does not do

| Topic | Status |
|-------|--------|
| Compile OpenVision without a Mac | Yes (GitHub Actions `xcode-27`) |
| Install on iPhone without App Store | Yes (AltStore Classic re-signs with *your* free Apple ID) |
| Apple ID / ChatGPT credentials in GitHub Actions | **Never** — configure ChatGPT Plus **inside the app** after install |
| Meta DAT Developer Mode (`META_APP_ID=0`) | Configured in CI; still needs Meta AI app Developer Mode on the phone |
| Meta Explorer / glasses hardware | **Not verified** until you test on your hardware |
| `increased-memory-limit` with free Apple ID | **Usually unavailable** — large on-device MLX models may crash |

Upstream OpenVision requires iOS **18+**, Meta Wearables DAT **0.9.0**, and Xcode-class toolchains. Official DAT device lists name Ray-Ban Meta, Meta glasses, Meta Ray-Ban Display, Oakley Meta HSTN/Vanguard — **“Meta Explorer” is not treated as proven compatible here**.

---

## One-shot automation (Windows PowerShell)

Prerequisites on the PC:

1. [Git for Windows](https://git-scm.com/download/win)
2. [GitHub CLI](https://cli.github.com/) (`gh`)
3. Sign in once: `gh auth login` (HTTPS, login to **Kn0xyc** or your account)

Then, from any folder:

```powershell
# 1) Fork + clone (skip fork if you already forked)
gh repo fork rayl15/OpenVision --clone=true --remote=true
cd OpenVision

# 2) Fetch this branch OR apply the patch from the agent package
git fetch origin
git checkout cursor/altstore-ipa-xcode27-8b8a 2>$null
if ($LASTEXITCODE -ne 0) {
  Write-Host "Branch not on remote yet — push the prepared local tree (see below)."
}

# 3) Push branch (if you have the local commits)
git push -u origin cursor/altstore-ipa-xcode27-8b8a

# 4) Trigger the IPA workflow
gh workflow run build-altstore-ipa.yml --ref cursor/altstore-ipa-xcode27-8b8a

# 5) Wait for the latest run on that branch
$runId = gh run list --workflow=build-altstore-ipa.yml --branch cursor/altstore-ipa-xcode27-8b8a --limit 1 --json databaseId --jq '.[0].databaseId'
gh run watch $runId --exit-status

# 6) Download IPA next to this folder
New-Item -ItemType Directory -Force -Path .\dist-download | Out-Null
gh run download $runId -n OpenVision-unsigned-arm64 -D .\dist-download
Get-FileHash .\dist-download\OpenVision-unsigned-arm64.ipa -Algorithm SHA256
```

Compare the SHA256 with `OpenVision-unsigned-arm64.ipa.sha256` in the same artifact.

---

## Install with AltStore Classic

1. On the PC, install **AltServer** (AltStore Classic companion) and start it.
2. Connect the iPhone by USB (or follow AltStore wireless pairing docs).
3. Install **AltStore** on the iPhone via AltServer (uses your **free Apple ID** — 7-day certificate).
4. Copy `OpenVision-unsigned-arm64.ipa` to the iPhone (Files / AirDrop / browser download).
5. In AltStore → **My Apps** → **+** → select the IPA → Install.
6. Trust the developer profile if iOS asks: **Settings → General → VPN & Device Management**.
7. Open OpenVision. Configure **ChatGPT Plus** under Settings → AI Backends → OpenAI → subscription sign-in (**in-app only**).
8. For glasses: Meta AI app → enable **Developer Mode** → OpenVision → Glasses → Register. Then Install/Update Glasses App if prompted.

Refresh the AltStore app before the 7-day free certificate expires (or every ~7 days).

---

## Free Apple ID / `increased-memory-limit`

OpenVision ships `com.apple.developer.kernel.increased-memory-limit` so large on-device VLMs (~3.6 GB) are less likely to be jetsam-killed.

| Signing path | Entitlement effect |
|--------------|--------------------|
| Paid Apple Developer Program + proper provisioning | Can be granted by Apple |
| Free Apple ID via AltStore Classic | Profile generally **omits** special entitlements → limit **not** active |
| Unsigned CI IPA before AltStore | Entitlement may exist in the bundle; **AltStore re-sign replaces** entitlements with what the free profile allows |

Practical guidance on a free account:

- Prefer **OpenAI / ChatGPT Plus (in-app)**, Gemini, Grok, or Hermes for heavy vision/chat.
- If using Local (MLX), start with the **smallest** models; expect kills on Gemma 4 E2B-class VLMs.
- A paid Apple Developer account is required before treating increased memory as available.

---

## Meta DAT Developer Mode (`META_APP_ID=0`)

CI sets:

```
META_APP_ID = 0
CLIENT_TOKEN = AR|0|developer-mode
DEVELOPMENT_TEAM =
```

Meta’s DAT docs/skills state that in Developer Mode, `MetaAppID` empty / `0` / unexpanded `$(META_APP_ID)` skips attestation. OpenVision pins DAT **0.9.0**; treat glasses pairing as **experimental until you verify** on your Meta Explorer hardware and firmware.

Still required on the phone:

1. Meta AI companion app installed and glasses set up there
2. Developer Mode enabled
3. Matching Meta AI app + glasses firmware for DAT 0.9.0 (see Meta Version Dependencies)

---

## Integrity checks after download

```powershell
Get-FileHash .\dist-download\OpenVision-unsigned-arm64.ipa -Algorithm SHA256
# Optional: confirm Payload structure
Expand-Archive is wrong for ipa — use:
tar -tf .\dist-download\OpenVision-unsigned-arm64.ipa | Select-String 'Payload/OpenVision.app'
```

Expected: ZIP with `Payload/OpenVision.app/...`, Mach-O **arm64**.

---

## Troubleshooting

| Symptom | Likely cause |
|---------|----------------|
| Actions job queued forever on `xcode-27` | GitHub macOS capacity; wait / re-run |
| `cannot execute tool 'metal'` | Metal Toolchain step failed — re-run workflow |
| Macro / plugin validation | Workflow already passes `-skipMacroValidation` / `-skipPackagePluginValidation` |
| App installs then immediately quits | Trust profile; or entitlements/crash — check device logs |
| Glasses register does nothing | Developer Mode off, or firmware/SDK mismatch — **do not assume Explorer support** |
| Local model crash / memory | Free signing without increased-memory-limit |
| ChatGPT features missing | Sign in **in-app**; CI never ships ChatGPT credentials |
