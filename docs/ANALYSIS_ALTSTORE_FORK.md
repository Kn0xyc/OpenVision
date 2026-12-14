# Analysis — OpenVision AltStore / no-Mac path

Generated for the Windows-only + iPhone + Meta Explorer + ChatGPT Plus setup.

## Upstream snapshot

| Item | Value |
|------|-------|
| Source | https://github.com/rayl15/OpenVision |
| App version (project.yml) | 2.15.0 (rebased on upstream v2.15.0) |
| iOS deployment | 18.0+ |
| Meta DAT pin | **exactVersion 0.9.0** (`meta-wearables-dat-ios`) |
| Existing CI | `.github/workflows/ci.yml` — `macos-26`, `DEVELOPER_DIR=Xcode_26.6`, unsigned `build-for-testing`, **no IPA artifact** |
| Signing in tree | Automatic + `OpenVision.entitlements` |
| Critical entitlement | `com.apple.developer.kernel.increased-memory-limit` |

SETUP.md still mentions DAT 0.4.0 in one place; **project.yml is authoritative (0.9.0)** and matches `GlassesManager` (`addCamera` / `Stream` 0.9 API).

## Dependencies (build-time)

- MWDATCore + MWDATCamera (Meta DAT 0.9.0)
- mlx-swift (PrismML `v0.31.6_prism`) + mlx-swift-lm (pinned revision for Xcode 27 SDK)
- FluidAudio, swift-huggingface, swift-transformers
- Vendored Kokoro (`Vendor/kokoro-ios`)
- XcodeGen from `project.yml`
- Metal Toolchain component (MLX shaders)

## Meta DAT + Developer Mode

Meta’s DAT getting-started skill documents that with **Developer Mode**, `MetaAppID` may be empty, `0`, or an unexpanded `$(META_APP_ID)` placeholder — attestation is skipped.

This fork’s CI uses `META_APP_ID=0` via `Config.xcconfig.ci`. That matches current Meta guidance for Developer Mode. **It does not prove glasses work** on a given SKU/firmware.

### Hardware — Meta Explorer

Official DAT version-dependency tables for 0.9.0 list: Ray-Ban Meta, Meta glasses, Meta Ray-Ban Display, Oakley Meta HSTN, Oakley Meta Vanguard (plus Optics on newer docs).

**“Meta Explorer” is not declared compatible here.** Treat pairing as untested until registration + camera stream succeed on your pair.

## Free Apple signing limits

| Constraint | Impact |
|------------|--------|
| Free Apple ID (AltStore) | 7-day cert, limited app slots, refresh required |
| `increased-memory-limit` | Needs paid Apple Developer provisioning; free AltStore profiles typically drop it |
| Large MLX VLMs | High risk of jetsam without the entitlement |
| ChatGPT Plus | Must be signed in **inside OpenVision** after install — never via Actions secrets |

## CI design (this fork)

- Runner: `xcode-27` (arm64 macOS image with Xcode 27.x)
- Output: `OpenVision-unsigned-arm64.ipa` + `.sha256` artifact
- No Apple ID, no ChatGPT/OpenAI keys, no Meta production secrets
- Workflow: `build-altstore-ipa.yml`
- Helper: `scripts/package-unsigned-ipa.sh`, `scripts/windows-bootstrap-altstore.ps1`

## Local agent host limitations (Europe/Paris machine)

- Host OS: Linux — **cannot compile iOS locally**
- GitHub SSH key on host is **not authorized** for Kn0xyc push
- Cursor cloud VM placement unavailable from this self-hosted coordinator
- Therefore: prepare commits + Windows `gh` bootstrap to fork/push/run Actions/download IPA
