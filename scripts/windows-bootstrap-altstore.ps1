#Requires -Version 5.1
<#
.SYNOPSIS
  Fork OpenVision (if needed), push the AltStore IPA branch, run GitHub Actions, download the IPA.

.NOTES
  - Never asks for Apple ID or ChatGPT credentials (those stay on your iPhone / in-app).
  - Requires: git, gh (GitHub CLI), authenticated as a user that can create the fork.
#>

param(
  [string]$ForkOwner = "",
  [string]$WorkDir = "$PWD\OpenVision-altstore",
  [string]$Branch = "cursor/altstore-ipa-xcode27-8b8a",
  [string]$Upstream = "rayl15/OpenVision"
)

$ErrorActionPreference = "Stop"

function Require-Cmd($name) {
  if (-not (Get-Command $name -ErrorAction SilentlyContinue)) {
    throw "Missing command '$name'. Install Git for Windows and GitHub CLI (gh), then re-run."
  }
}

Require-Cmd git
Require-Cmd gh

Write-Host "==> Checking GitHub auth"
gh auth status

if (-not $ForkOwner) {
  $ForkOwner = gh api user --jq .login
}
$ForkRepo = "$ForkOwner/OpenVision"

Write-Host "==> Target fork: $ForkRepo"

# Create fork if missing
$exists = $true
try { gh repo view $ForkRepo | Out-Null } catch { $exists = $false }
if (-not $exists) {
  Write-Host "==> Creating fork of $Upstream"
  gh repo fork $Upstream --clone=false --default-branch-only=false
}

if (Test-Path $WorkDir) {
  Write-Host "==> Reusing $WorkDir"
  Set-Location $WorkDir
} else {
  Write-Host "==> Cloning $ForkRepo -> $WorkDir"
  gh repo clone $ForkRepo $WorkDir
  Set-Location $WorkDir
}

git remote add upstream "https://github.com/$Upstream.git" 2>$null
git fetch upstream
git fetch origin

# Prefer existing remote branch; otherwise create from upstream/main and expect local commits/patch
$hasBranch = git ls-remote --heads origin $Branch
if ($hasBranch) {
  git checkout $Branch
  git pull --ff-only origin $Branch
} else {
  Write-Host "==> Branch $Branch not on fork yet."
  Write-Host "    If you received agent commits as a patch/bundle, apply them now, then re-run."
  Write-Host "    Creating local branch from upstream/main..."
  git checkout -B $Branch upstream/main
}

# Ensure workflow files exist
if (-not (Test-Path ".github\workflows\build-altstore-ipa.yml")) {
  throw "Workflow missing. Apply the agent patch (docs/ALTSTORE_WINDOWS.md) before continuing."
}

Write-Host "==> Pushing $Branch"
git push -u origin $Branch

Write-Host "==> Dispatching build-altstore-ipa.yml"
gh workflow run build-altstore-ipa.yml --ref $Branch

Start-Sleep -Seconds 5
$runId = gh run list --workflow=build-altstore-ipa.yml --branch $Branch --limit 1 --json databaseId --jq ".[0].databaseId"
if (-not $runId) { throw "No workflow run found." }
Write-Host "==> Watching run $runId"
gh run watch $runId --exit-status

$out = Join-Path $WorkDir "dist-download"
New-Item -ItemType Directory -Force -Path $out | Out-Null
gh run download $runId -n OpenVision-unsigned-arm64 -D $out

$ipa = Join-Path $out "OpenVision-unsigned-arm64.ipa"
if (-not (Test-Path $ipa)) { throw "IPA not downloaded." }

$hash = Get-FileHash $ipa -Algorithm SHA256
Write-Host ""
Write-Host "IPA ready: $ipa"
Write-Host "SHA256: $($hash.Hash)"
$expected = Join-Path $out "OpenVision-unsigned-arm64.ipa.sha256"
if (Test-Path $expected) {
  Write-Host "Expected: $(Get-Content $expected)"
}
Write-Host ""
Write-Host "Next: install with AltStore Classic (see docs/ALTSTORE_WINDOWS.md)."
Write-Host "Meta Explorer hardware compatibility is NOT claimed until you test on-device."
