# Windows Release packaging and asset verification

## 1.1.11 built-in voice input (2027-01-02)

Voice is built from the `feat/wenshu-voice` branch of
`SeanWang114514/say-it`, using the exact commit in `voice/source.json`.
See that checkout's `README-WENSHU.md` for the dual frontend/Rust build flags
and runtime files. This is a source integration, not a bundled official installer.
The complete corresponding voice source snapshot is also a Release attachment.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File packaging/build-release.ps1 -Version 1.1.11 -KeepStage -NativeRuntime <pinned-native-runtime> -VoicePayload <built-voice-payload> -TrayExe <compiled-tray.exe> -DataRoot <curated-profile-data> -PackageRoot <suite-packager>
```

The voice payload includes `WenshuVoice.exe`, `context-probe.exe`, `sayit-llm.exe`,
the native runtime DLLs, OCR resources, license notices, LICENSE and `source.json`.
The builder validates first-party tool hashes independently even though the legacy
suite packager still carries an older first-party UI pin. The six native binaries
retain the 1.1.10 lock; keyboard inference and local GPT-2 weights are unchanged.

The legacy suite packager is still an external build input and temporarily stages
its pinned old SayIt assets. The final builder removes that tree, overlays the new
voice tree and rejects old installers before ZIP/EXE generation. This transitional
build dependency is not an installed runtime dependency.

Verify the final stage using `tests/test_release_payload.ps1` and
`verify-install.ps1 -SourceRehearsal -SkipRegistry -SkipProcess`.
These are isolated file tests, not a Windows system installation or microphone test.
The new voice UI needs Microsoft Edge WebView2 Runtime; Windows 11 normally provides
it. A system without WebView2 must install that runtime before using voice.

The `out/` installer is not automatically deployed by this build command. No GUI,
microphone, paid provider or production configuration is touched by the build.

## 1.1.10 native runtime input (2027-01-02)

Supply `-NativeRuntime <directory>` to `build-release.ps1`. The directory must contain
the six binaries pinned by `packaging/native-runtime.lock.json`; the builder validates
size and SHA-256 before building and overlays these binaries over the legacy base
runtime. Its exact host commit/run and native patch provenance are recorded in
`build-info.json.nativeRuntime`. It does not read binaries from Program Files.

The host input is `SeanWang114514/weasel-vmenu` release `wenshu-43` at commit
`906f27a0e9a7972db0f65dff941de5c1ffcd5d26`. Build `rime.dll` with the pinned generator
`dev/scripts/patch-nova-joint-repick.py` and the existing MSVC/librime/ggml build,
or use the matching native runtime asset accompanying v1.1.10. The corresponding
plugin source snapshot is published separately; no model download is needed when
reusing the local baseline model files.

```powershell
pwsh -NoProfile -File packaging/build-release.ps1 -Version 1.1.10 -KeepStage -NativeRuntime D:/wenshu-native-topn/runtime-1.1.10
```

This changes the release payload, not the current installation. Administrator
installation, live TSF focus/Win-key behavior and real cold sign-in require separate
acceptance. See `docs/CONTEXT-STARTUP-GENERAL-FIX-20270102.md`.

## Current release: 1.1.8 (2027-01-01)

The distributable 1.1.8 artifacts are built by `packaging\build-release.ps1` and published as GitHub Release assets (`WenshuIME-Setup-1.1.8.exe`, `WenshuIME-1.1.8.zip`, `SHA256SUMS.txt`):

```powershell
pwsh -NoProfile -File packaging\build-release.ps1 -Version 1.1.8 -KeepStage
```

Build inputs outside the public checkout:

- `..\wenshu-package\build-package.ps1` (full suite packager) and `..\wenshu-package\profile-data` (curated data seed; no developer `%APPDATA%`).
- Compiled `VMenuSettingsRs\target\x86_64-pc-windows-gnu\release\vmenu-settings.exe` and `dev\tray-brand\target\x86_64-pc-windows-gnu\release\wenshu-brand-tray.exe`.
- Inno Setup 6 (`ISCC.exe`), Windows PowerShell 5.1, and the pinned vendored runtime/model files. The public repository intentionally does not carry large model/installer binaries, so a fresh clone cannot rebuild the installer byte-for-byte from source alone; use the published Release assets or supply these inputs.

`build-release.ps1` moves GPT-2 and neural models to the read-only shared program data layout, overwrites install/uninstall/verify scripts with the reviewed copies in `packaging\scripts`, checks UTF-8 BOM and PowerShell 5.1 parsing, pins SHA-256 for `rime.dll`, models, four prediction Lua modules and the tool manifest, rebuilds `SHA256SUMS.txt`, and writes the ZIP and Inno Setup EXE to `out/`.

Validation after build:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\test_release_payload.ps1 -ReportPath output.json
powershell -NoProfile -ExecutionPolicy Bypass -File stage\WenshuIME-1.1.8\verify-install.ps1 -ProgramDir stage\WenshuIME-1.1.8 -SourceRehearsal -SkipRegistry -SkipProcess
```

The release-specific evidence is recorded in `docs\RELEASE-1.1.8.md` and the local `output\release-1.1.8\` archive. Installer EXE and ZIP are gitignored under `out/` and attached to the GitHub Release instead of being committed.

---

The sections below describe older 1.0.16 / NSIS packaging history and are retained for provenance only.

## Current published asset (audited, not republished)

The GitHub Release tag is **v0.17.4.53-wenshu** in `SeanWang114514/wenshu-ime`. Its single asset is `wenshu-ime-0.17.4.53-installer.exe` (29,194,428 bytes, SHA-256 `80b5a181ad1a75423329a0c0c866b7278ed0b30bb42941b5eeecab67e8454904`). The lock is [`release-assets.lock.json`](./release-assets.lock.json); validation is in [`verify-release-asset.ps1`](./verify-release-asset.ps1).

Run this from the repository root after downloading the asset:

```powershell
pwsh -NoProfile -File packaging\verify-release-asset.ps1 -AssetPath .\wenshu-ime-0.17.4.53-installer.exe
```

Without `-AssetPath`, the verifier fetches the fixed URL from GitHub (network required, ~29 MB). It always checks length and SHA-256; 7-Zip is optional for archive inventory checks (pass `-SevenZipPath` to select it). It only lists archive entries and never launches or installs the executable.

## What the published installer contains—and does not

The verified installer is an x64 NSIS 3 Unicode container. Its archive contains the Weasel runtime, Rime data, `profile\VMenuSettings.exe` and `profile\VoiceOverlay.exe`. The upstream release notes describe the local voice model as user-supplied. The archive does **not** contain `llama-server.exe`, `Qwen3-ASR-0.6B-Q8_0.gguf`, or `mmproj-Qwen3-ASR-0.6B-Q8_0.gguf`; therefore this asset is not an offline/self-contained local-ASR bundle. Cloud ASR also needs a network connection and user configuration. Do not describe this release as shipping offline voice recognition.

The embedded upstream Weasel README says Windows 8.1–11; this was read from the installer payload, not verified on clean OS installations. The published release is an x64 installer (the payload includes both 32-bit and 64-bit TSF modules); no ARM64 build has been audited.

## Source build status and local package builder

The repository does not contain the `install.nsi` file referenced by the old README build command. The release asset can be hash-verified, but the current installer cannot presently be regenerated from this checkout. `packaging\build-release.ps1` is a separate older suite packager and is not evidence that the published NSIS installer is reproducible.

The companion local package builder at `D:\VibeCoding\wenshu-package\build-package.ps1` was hardened to:

- Use this lock's exact upstream Weasel installer as its default runtime-data source, verifying byte count and SHA-256 before extraction. Missing input is fetched from the pinned GitHub URL; the clean build therefore needs network once, and 7-Zip as a build-time extractor.
- Never discover `WenshuServer` or default to `Program Files\Wenshu` for build inputs.
- Require an explicit curated `profile-data` directory or `-DataRoot`. It no longer falls back to the build machine's `%APPDATA%\Wenshu`. Use `-ProfileSource repo`; do not pass `-ProfileSource live` for a reproducible release.
- Verify a local branded-binary snapshot and its component hashes before packaging. Those local files have no supplied upstream URL/source commit, so the lock guarantees byte identity only—not upstream provenance. Replace them with a documented tagged source/release before claiming a fully reproducible first-party build.

The data seed is not checked into the application repository. A clean-machine complete build is therefore intentionally fail-closed until the release owner supplies a curated, distributable seed (including the mandatory dictionaries/model files); do not silently copy a developer's `%APPDATA%` or add private user data to GitHub.

## Safe local smoke test (no install, no user-profile writes)

1. Download the locked installer to a scratch directory and run the verifier above.
2. Prepare a curated seed outside the checkout. Keep build output in a separate empty temp directory and pass its path explicitly.
3. Dry-run the package builder (replace paths with your scratch paths):

```powershell
$scratch = Join-Path $env:TEMP ("wenshu-smoke-$([guid]::NewGuid().ToString('N'))")
New-Item -ItemType Directory $scratch | Out-Null
& D:\VibeCoding\wenshu-package\build-package.ps1 `
  -DryRun -Version 9.9.9 `
  -RepoRoot (Get-Location).Path `
  -BaseAsset .\wenshu-ime-0.17.4.53-installer.exe `
  -DataRoot D:\release-inputs\profile-data `
  -OutDir (Join-Path $scratch out) -SkipSyncCheck
```

`-DryRun` only performs preflight/reporting and does not stage files. A real local package build should use a dedicated temp `-OutDir`, and still must not run either install script/installer or touch the real user profile for this validation. A ZIP/stage smoke test is not an installation test.

## Include parallel source changes

Build only from the final integrated checkout after parallel work has landed. Set `-RepoRoot` to that exact checkout, rebuild any compiled UI from its merged Rust sources, then stage a newly reviewed/locked vendor binary set. The builder copies several top-level helper executables from `-RepoRoot`; it does not compile those executables itself. Compare the final package manifest and hashes against the same merged source revision before any later release work. This task performed no install, upload, release creation, or push.

## Local verification package built this round (not published)

A real ZIP was built locally from the integrated sources to prove the package chain now ships the NEW UI and voice overlay:

```
D:\VibeCoding\wenshu-package\out-verify-20261213\WenshuIME-1.0.16.zip
size  = 149,663,840 bytes (142.7 MB)
sha256= 6A7C944D93FEC8B702F61334DC7D704A27A0070C3288BD59F30F8EEC4F3FD286
```

Inputs: `-RepoRoot` = this repository, `-ProgRoot` = an already-extracted pinned runtime (offline, no 29 MB re-download), `-DataRoot` = `D:\VibeCoding\wenshu-package\out-test\WenshuIME-1.0.0\user` (verification only — NOT a confirmed redistributable seed), `-ProfileSource repo`, `-SkipSyncCheck`. Compiled binaries were supplied via `-UiExe` (fresh settings UI) and `-VoiceExe` (voice overlay with the pure-文枢 config-dir fix).

Two builder changes made this possible: (1) stage/tools is force-overwritten with the freshly compiled UI and VoiceOverlay.exe and each copy is checked for SHA-256 equality; (2) the tools glob now also collects `语音*.bat` so the overlay launcher ships. Reading bytes back out of the finished ZIP confirmed `tools/VMenuSettings-Wenshu.exe` = `844B8B14BB11B97220C6485664225AB4F3AEFE5604C8E03E3884CFA79417890E` and `tools/VoiceOverlay.exe` = `A16D72BFDDE4BD24FB2A828D03E4023F6ADEFAA0618BDA4E6976F149227F0470`, with install.ps1, the install .bat, the watcher, the voice-overlay .bat, WenshuServer.exe, wenshu.dll and gpt2.gguf all present. Secret scan reported no hits.

This ZIP is a manual-install package (run `安装文枢输入法.bat`), not an NSIS installer, and it was NOT installed on any machine. It is evidence that the build chain can now produce a self-consistent 文枢 package; it is not yet proof of a clean-machine install.

## Independent packaging review and final self-extracting installer (not published)

An independent read-only review (subagent) of the package chain found four actionable issues, all fixed and rebuilt into the final package:

- **C1 (reboot identity)** — the old install.ps1 started the watcher once but registered no autostart, so after a reboot the IME, voice overlay and server were gone. install.ps1 now writes HKCU Run keys `WenshuVMenuWatcher`, `WenshuVoiceOverlay` and `WenshuServer`, and immediately launches the watcher and VoiceOverlay.exe. It uses 文枢-specific key names and does not touch the Weasel keys.
- **M1 (unpinned tool binaries)** — `release-assets.lock.json` now carries a `firstpartyTools` section pinning SHA-256 for `VMenuSettings-Wenshu.exe` (844B8B14…) and `VoiceOverlay.exe` (A16D72BF…). `build-package.ps1` throws if the staged UI/voice hash differs unless `-AllowUnpinnedTool` is passed. The r2 build log confirms the pin was enforced.
- **M2 (false success)** — a non-zero `WenshuDeployer.exe /deploy` now writes `%APPDATA%\Wenshu\deploy-failed.txt` and throws instead of warning and reporting a successful install.
- **m1** — the voice launcher bat no longer falls back to a pythonw-driven `voice-overlay.py` that is absent from the package; it emits an explicit error.

Corrected package and installer (both local, unpublished):

```
D:\VibeCoding\wenshu-package\out-verify-20261213-r2\WenshuIME-1.0.16.zip
size   = 149,664,601 bytes (142.7 MB)
sha256 = 98782430A59549307A8D31427EA761514E533837FD92DB5F9BE8D231F83BD823

D:\VibeCoding\wenshu-package\out-verify-20261213-r2\WenshuIME-1.0.16-Setup.exe
size   = 138,524,417 bytes
sha256 = 4BEB061CDC8B419096C5FF9C6D3E647F20F14B60C6DC8F3925875A5729227C59
```

The Setup.exe is a 7-Zip SFX that self-elevates (via an ASCII-named setup.bat) and runs the corrected install.ps1. Its 7z integrity test reports 244 files OK; bytes extracted from the SFX confirm `tools/VMenuSettings-Wenshu.exe` = `844B8B14BB11B97220C6485664225AB4F3AEFE5604C8E03E3884CFA79417890E` and `tools/VoiceOverlay.exe` = `A16D72BFDDE4BD24FB2A828D03E4023F6ADEFAA0618BDA4E6976F149227F0470` — lossless packaging. The three autostart keys, the deploy hard-fail and the removed python fallback were each verified from the bytes inside the r2 ZIP. This is a self-installing package, not an NSIS installer, and it was NOT run on any machine — clean-VM install, reboot autostart and uninstall remain unvalidated.

## Isolated install-logic rehearsal (runtime-level, not a real install)

To move beyond static review, the SFX payload was extracted to an isolated directory and install.ps1 was executed with ONLY its genuine side effects stubbed (admin check, TSF/deployer native calls, process termination, watcher/server/overlay launches, and HKCU Run writes were redirected/skipped). The file-copy logic ran verbatim. Assertion results:

- Program directory: VMenuSettings-Wenshu.exe (new UI), VoiceOverlay.exe (fixed voice), WenshuServer.exe, wenshu.dll + wenshux64.dll (TSF), rime.dll, vmenu-watcher-wenshu.ps1, repair-wenshu.ps1, data\ — all present.
- User data: cn_dicts, lua, opencc, nova_lm\gpt2.gguf — all present.
- Each autostart target referenced by the Run keys (watcher .ps1, VoiceOverlay.exe, WenshuServer.exe) exists after install.
- Installed UI hash = `844B8B14…`, installed voice hash = `A16D72BF…` — identical to the compiled binaries.
- The HKCU Run keys written by this rehearsal were removed afterwards; the host machine's pre-existing state was confirmed intact (no 文枢 autostart keys existed before or after; the Weasel key was untouched).

This proves the installer's copy/layout logic and post-install file presence are self-consistent. It does NOT replace a real clean-VM install: TSF registration, WenshuDeployer /deploy, actual service/overlay launch and UAC/SmartScreen behavior were stubbed and remain unverified.

## r3: rebuilt with tuned candidate threshold (not published)

The candidate-rerank threshold was tuned from STRONG_P=0.02 to 0.003 based on a faithful, threshold-swept, independently held-out evaluation. All Tatoeba samples were fetched at runtime and discarded; no corpus file was persisted. Evidence is in docs/PREDICTION-VALIDATION.md. Because the source package embeds the Lua filter, the ZIP and SFX were rebuilt so the deliverable matches the source.

- ZIP: D:\VibeCoding\wenshu-package\out-verify-20261213-r3\WenshuIME-1.0.16.zip — 149,664,663 bytes, SHA-256 0621955B9F7EFC055447320D0F07B9E4C4B3C8C53F17CB281818F81429CC382B, entries=243.
- Self-extracting Setup.exe: D:\VibeCoding\wenshu-package\out-verify-20261213-r3\WenshuIME-1.0.16-Setup.exe — 138,527,336 bytes, SHA-256 6161AE5876E055EE1EEEA3448661DC1F8AAB06206004630394BA458E4DE9C321. 7z integrity test OK (244 files).
- Built with the same reviewed build-package.ps1 (repo rime-sandbox profile, pinned binary hashes, no secret hits) and a build-sfx.ps1 pointing all paths at the r3 directory.
- Readback from inside Setup.exe: user/lua/predict_filter.lua has STRONG_P=0.003; tools/VMenuSettings-Wenshu.exe SHA-256 844B8B14… and tools/VoiceOverlay.exe SHA-256 A16D72BF… unchanged; install.ps1 still contains all three autostart keys plus the deploy-failure throw; 语音输入-悬浮球.bat has no pythonw fallback and keeps the [error] marker.
- Regression suite after the threshold change: 21 Lua prediction cases PASS, 4 branding tests OK, settings --hotkeytest OK, --pacetest OK, voice-overlay --selftest OK (134 checks).

The r3 ZIP/SFX still reflect the same package-chain limitations (manual install script, not NSIS; no clean-VM install, no publish). The r2 ZIP/SFX remain as the pre-threshold-change artifacts.

## r4: SFX self-elevation race fix (not published)

Code review of the r3 SFX launcher found a self-elevation race: `setup.bat` spawned an elevated copy with `Start-Process -Verb RunAs` and then immediately `exit /b`. 7z.sfx contains `RemoveDirectoryW`/`DeleteFileW` cleanup logic; if the SFX deletes its temp extraction folder after RunProgram exits, the elevated copy could lose access to `install.ps1` — a plausible contributor to the reported "installed but it is not this software" symptom. This was a code-review finding, not reproduced at runtime (the isolated SFX probe could not launch setup.bat on this host).

- Fix in `build-sfx.ps1` launcher: `Start-Process -Verb RunAs -Wait`, wrapped in try/catch so a cancelled UAC prompt reports instead of silently continuing; `install.ps1` non-zero exit now prints `[ERROR] Installation failed` and pauses before exit.
- Rebuilt from the unchanged r3 ZIP (payload identical): Setup.exe D:\VibeCoding\wenshu-package\out-verify-20261213-r4\WenshuIME-1.0.16-Setup.exe — 138,524,832 bytes, SHA-256 99C1B9825FB01C7565F9F18F951CBC9EFA3A64B4D56DFCBB9F27CD26FC5C303C. 7z integrity test OK (244 files).
- Readback from inside the r4 SFX: setup.bat contains `-Wait`, the elevation try/catch and the failure message; tools/VMenuSettings-Wenshu.exe and tools/VoiceOverlay.exe hashes unchanged; `STRONG_P = 0.003` unchanged.
- Still not validated: real UAC/clean-VM install, TSF registration, /deploy, service/overlay launch. r3 artifacts kept for comparison.

## Voice bubble above candidate: runtime geometry verification

The requirement "voice bubble sits above the candidate panel while voice input is active" was previously backed only by geometry logs. This round produced an independent runtime check:

- Created a real Win32 window with class `WeaselUIClass` and styles `WS_EX_TOOLWINDOW | WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_NOACTIVATE` at rect `(700,360)-(932,465)` — the same class/style pair `ui.rs::enum_candidate` uses to identify a Weasel candidate panel.
- Launched the packaged `voice-overlay.exe --debug-opaque` (no_send=true, so the live IME is untouched). Enumerated windows owned by that process: `VoicePillWnd0` at `(775,309)-(858,356)`.
- Assertion: pill bottom `356` <= candidate top `360` (sits fully above), and pill center-x `816` == candidate center-x `816` (centered). `VERDICT PASS`, reproduced twice.
- `ui.rs` placement logic reads: candidate top - pill height - gap (DPI-scaled), preferring above and only falling below when the candidate is flush with the work-area top. The runtime result matches that logic.
- Caveat: this uses a synthetic candidate window, not a real Weasel panel during live dictation. The screenshot capture was obscured by the foreground GUI, so the evidence is Win32 window geometry, not a photo of a live session.

## Candidate status icon audit (r3 package)

The status icon beside candidates is preserved intentionally while user-facing branding is de-Weaseled. Verified from the r3 package bytes:

- `user/zh.ico` (38,611 bytes, SHA-256 prefix 4C0F7E03389900D9) renders the 「中」 glyph; `user/en.ico` (46,850 bytes, SHA-256 prefix 186918D9F79B120D) renders the red-boxed `A` matching the reference screenshot. Visual previews were rendered from the packaged ICOs in the r3 directory (`ico-preview-zh.png`, `ico-preview-en.png`).
- `user/rime_ice.custom.yaml` sets `patch/schema/zhung_icon: zh.ico` and `patch/schema/ascii_icon: en.ico`. `user/weasel.yaml` and `shared/weasel.yaml` contain no conflicting icon keys, so Weasel resolves these relative paths from the Rime user directory — which the installer populates via its `user/*` copy. `install.ps1` copies `user/*` wholesale with no `*.ico` exclusion, so both files land in `%APPDATA%\Wenshu\` next to the schema that references them.
- Remaining `Weasel` strings in the shipped binaries are internal/low-level symbols (e.g. `WeaselTSF`, `WeaselPanel`, `Software\...\Rime\Weasel`, build paths), consistent with keeping the Rime/Weasel engine underneath while removing its UI branding. No user-visible "小狼毫 / 小狼 v 功能 / 小狼毫原生设置" string remains in the new settings binary.

This is a static/package-level confirmation. Actual icon rendering on a freshly installed machine still requires the clean-VM check listed below.

## r5: direct-launch config discovery fix (not published)

Found and fixed a real integration bug this round: `VMenuSettingsRs/src/main.rs` only read `HKCU\Software\Rime\Weasel\RimeUserDir` and `%APPDATA%\Rime`. 文枢 installs write `HKCU\Software\Wenshu\IME\RimeUserDir` and `%APPDATA%\Wenshu`. The watcher passes `--rime` explicitly, so an install opened via the watcher was fine; but double-clicking `VMenuSettings-Wenshu.exe` directly on a 文枢-only PC would fall through to a nonexistent `D:\rime-sandbox` and show no configuration — the same symptom as "installed but it is not this software".

- `resolve_rime_dir()` now checks 文枢 registry key first, then Weasel fallback; checks `%APPDATA%\Wenshu` before `%APPDATA%\Rime`. `reg_rime_user_dir()` split into a 文枢-first wrapper + `reg_rime_user_dir_from()` helper.
- Rebuilt UI exe: `D:\VibeCoding\wenshu-ime\VMenuSettingsRs\target\x86_64-pc-windows-gnu\release\vmenu-settings.exe` — 780,800 bytes, SHA-256 1A9491F78A4231CD7C87A7A16A0FFCBCF84408F2612B13B70FD1F442EEC7978A. `--hotkeytest` and `--pacetest` OK.
- Updated `scripts/release-assets.lock.json` `firstpartyTools["VMenuSettings-Wenshu.exe"]` to the new hash; package builder pinned-tool check passed with the new value.
- r5 rebuilt (splatting params same as r3/r4, OutDir=...r5): ZIP 149,682,972 B SHA-256 DFEB622BF6CA7302243877739720ECA9E13423E5C4FDE8D8AAC114B2995EEE0D. SFX `out-verify-20261213-r5\WenshuIME-1.0.16-Setup.exe` 138,537,590 B SHA-256 68C17F657ABAE2E7BF317B8CA4132593F0A6ABEA3E377C23B38E0BCFAA9F36BB; 7z t 244 files OK.
- SFX readback: UI SHA 1A9491F7… (new build), Voice SHA A16D72BF… (unchanged), `STRONG_P = 0.003`, 3 autostart keys present. The direct-launch config bug is fixed in the distributed binary; clean-VM install still not run.

## r6: stronger package self-check (not published)

The shipped `verify-install.ps1` now emits machine-readable PASS/FAIL lines and `ACCEPT_RESULT: PASS|FAIL n/total`, so the another-PC acceptance can be reduced to running `verify-install.bat` and pasting one block. It checks the r5/r6 UI and voice exe hashes, three HKCU autostart keys, absence of `deploy-failed.txt`, zh.ico/en.ico and their schema mapping, `STRONG_P = 0.003`, the `文枢 -> 输入法` phrase rule, predict filter in compiled/source chain, and 文枢 config keys in the UI/voice binaries while asserting no user-visible 小狼毫 strings in the UI binary.

- Script: `D:/VibeCoding/wenshu-package/scripts/verify-install.ps1`, UTF-8 with BOM; supports `-ProgramDir`, `-UserDataDir`, `-SkipRegistry` for rehearsal. Default invocation from the package is argument-free.
- Rehearsal on an r6 isolated installed-layout copy using Windows PowerShell 5.1: `ACCEPT_RESULT: PASS 13/13`, exit 0. The same script extracted from the r6 SFX also produced `ACCEPT_RESULT: PASS 13/13` under PowerShell 5.1.
- Found and fixed a real compatibility bug during rehearsal: `edit` removed the UTF-8 BOM, so Windows PowerShell 5.1 misread Chinese string literals as ANSI and failed parsing. BOM restored to `EF-BB-BF`; both source and packaged script now parse and run under PS 5.1.
- r6 ZIP: `D:/VibeCoding/wenshu-package/out-verify-20261213-r6/WenshuIME-1.0.16.zip` — 149,684,739 bytes, SHA-256 69179DFDDDC0C5DC8533142551ABEAF827A83EA21615E3A9450C32FAB66210FE. Builder: lua 22 / config 4 / data 7, secret scan 171 text files clean, 243 entries.
- r6 SFX: `D:/VibeCoding/wenshu-package/out-verify-20261213-r6/WenshuIME-1.0.16-Setup.exe` — 138,536,759 bytes, SHA-256 8639C550320DC0B7AC74B0ED67990BA3E62092197A744446031979E8F9E671B9, 7z integrity 244 files OK. This supersedes r5 only because of the stronger verifier; engine/UI/voice/config payload is otherwise unchanged.
- Still NOT validated: real clean-VM/another-PC install, UAC, TSF registration, deployment service runs, reboot autostart, uninstall retention, and publish destination.
## r7: uninstall residue + verifier exit code (not published)

The another-PC verifier needed two real corrections before hand-off:

- `scripts/uninstall.ps1` previously removed only the 文枢 registry key and program directory. It now removes HKCU Run values `WenshuVMenuWatcher`, `WenshuVoiceOverlay`, `WenshuServer` and stops only processes whose `ExecutablePath` is under the install directory (plus the watcher by script command line). An isolated PowerShell 5.1 rehearsal confirmed `PF_REMOVED`, `USER_DATA_KEPT`, `IME_KEY_REMOVED`, all three `AUTOSTART_REMOVED_*`, and `UNRELATED_KEPT`.
- `verify-install.ps1` printed `ACCEPT_RESULT: FAIL` but exited 0, which would silently pass scripted callers. It now prints `SELFCHECK_EXIT=n` and exits with that code; `verify-install.bat` echoes the code too. Extracted r7 SFX: `ACCEPT_RESULT: PASS 13/13`, `SELFCHECK_EXIT=0`, exit 0. Tampered UI exe + `STRONG_P=0.020`: `ACCEPT_RESULT: FAIL 11/13`, exit 1. UTF-8 BOM retained on all three scripts so PS 5.1 parses Chinese strings correctly.
- r7 ZIP: `D:/VibeCoding/wenshu-package/out-verify-20261213-r7/WenshuIME-1.0.16.zip` — 149,685,161 bytes, SHA-256 247EF2F31EF09AEC96FE82D4565AB5DBB6379584010C5E8637D252CAE9ED9BEB; builder preflight lua 22/config 4/data 7, secret scan 171 clean, 243 entries.
- r7 SFX: `D:/VibeCoding/wenshu-package/out-verify-20261213-r7/WenshuIME-1.0.16-Setup.exe` — 138,540,817 bytes, SHA-256 6254DEA3AFFC03D6422313D54B18F9D2D7484B949EB04E8343B185D9E66F2728; 7z integrity 244 files OK; setup.bat keeps `-Wait`, UAC-cancel and failure messages. Extracted UI/voice hashes and `STRONG_P = 0.003` unchanged. This supersedes r6 only for the installer/uninstaller/verifier scripts; clean-VM install and publish are still outstanding.

## r8: verifier false-positive hardening (not published)

The r7 verifier reported PASS 13/13 even if TSF registration, the program directory or core binaries were missing. It now makes installation-integrity facts part of the machine-readable result. On a real installed PC (no rehearsal switches) it evaluates 24 checks: program dir, six core binaries, user dir, GPT-2 model, compiled schema and nova_lm_filter, 文枢 HKCU key, TSF CLSID, WenshuServer process, three autostart keys, UI/voice hashes, deploy marker, zh.ico/en.ico and schema mapping, STRONG_P = 0.001 / PREDICT_STRONG_P_001, phrase rule, schema filter chain, and UI/voice brand markers. -SkipRegistry, -SkipProcess and -SourceRehearsal exist only for source-layout rehearsals; they skip checks that require a real install and reduce the count to 21.

- r8 ZIP: `D:/VibeCoding/wenshu-package/out-verify-20261213-r8/WenshuIME-1.0.16.zip` — 149,685,766 bytes, SHA-256 2799049E55AC68739DD6A5C317C2EE64E0CCFF9A8787B3C4E6660751DB49E759; builder preflight lua 22/config 4/data 7, secret scan 171 clean, 243 entries.
- r8 SFX: `D:/VibeCoding/wenshu-package/out-verify-20261213-r8/WenshuIME-1.0.16-Setup.exe` — 138,544,276 bytes, SHA-256 895BCFAAFCF11A1BDE9B2B97746F73889A0DE16B754A57E0C125568BF620D49B; 7z integrity 244 files OK.
- `SHA256SUMS.txt` was generated in the r8 directory covering Setup.exe, ZIP, checklist, install/uninstall/verify scripts, and the two first-party exes. The checklist copy in the r8 directory was refreshed to reference it.
- Extracted r8 SFX source rehearsal: `ACCEPT_RESULT: PASS 21/21`, `SELFCHECK_EXIT=0`, exit 0; CORE_BINARIES resolved bin/ and GPT2_MODEL resolved nova_lm/gpt2.gguf correctly. A negative rehearsal deleting bin/rime.dll produced FAIL CORE_BINARIES, ACCEPT_RESULT FAIL 20/21, exit 1.
- UTF-8 BOM retained on verify-install.ps1 and verify-install.bat for Windows PowerShell 5.1. This supersedes r7 only for verifier coverage; engine/UI/voice/config payload is unchanged.
- Final full-layout rehearsal on this host: a temp `Program` dir received r8 `bin/* + tools/*`; a temp `User` dir received r8 `user/*` plus the real `%APPDATA%\Wenshu\build/*` to simulate deployer output. `HKCU\Software\Wenshu\IME\RimeUserDir` and the three HKCU Run keys were temporarily pointed at the temp layout, then restored. Result: `ACCEPT_RESULT: PASS 24/24`, `FULL_LAYOUT_VERIFY_EXIT=0`; after restore `RimeUserDir=C:\Users\SeanWang\AppData\Roaming\Wenshu` and all three Run keys were `<absent>`. An earlier attempt that reused the real stale user directory failed only `PREDICT_STRONG_P_003` and `PREDICT_PHRASE_RULE` (FAIL 22/24); that was host residue from an older install, not a package defect. Clean-VM/another-PC install and publish are still outstanding.
## r9: threshold retune 0.003 -> 0.001 (not published)

A 20-seed repeated holdout on the same tiny runtime-fetched Tatoeba sample showed the earlier 0.003 threshold was too conservative: mean holdout top1 0.0=0.7279, 0.001=0.7240, 0.003=0.7024, with mean demotions about 44/31/19 respectively. 0.001 keeps nearly all of the top1 gain of 0.0 while cutting demotions by roughly a third, and beats 0.003 by about 2.2 points. Production predict_filter.lua and the packaged verifier were changed to 0.001 / PREDICT_STRONG_P_001. Faithful candidate-rerank eval at 0.001: natural top1 0.4836 -> 0.7233 (+24.0 pts), MRR 0.6136 -> 0.8104, demoted 43. All samples remained in memory and were discarded.

- r9 ZIP: D:/VibeCoding/wenshu-package/out-verify-20261213-r9/WenshuIME-1.0.16.zip — 149,685,792 bytes, SHA-256 855B3852B65CC8F541E7B0AA757ACE81612E88C81EE2C0DAA71965EEE2982FBD; builder preflight lua 22/config 4/data 7, secret scan 171 clean, 243 entries.
- r9 SFX: D:/VibeCoding/wenshu-package/out-verify-20261213-r9/WenshuIME-1.0.16-Setup.exe — 138,541,174 bytes, SHA-256 7D012DA438897966B4E95BB6857855EE55FE12E07E293C6444E068020A725C1F; 7z integrity 244 files OK.
- Editing verify-install.ps1 stripped its UTF-8 BOM, which made Windows PowerShell 5.1 parse Chinese literals as ANSI and fail with a parser error about a missing closing parenthesis in a method call. BOM EF-BB-BF was restored in both the source script and the staged copy before the final r9 rebuild; this is a recurring edit hazard, not a package design change.
- Extracted r9 SFX readback: STRONG_P_001=True, VERIFY_OLD_P003=False, UI SHA 1A9491F7..., voice SHA A16D72BF..., three autostart keys present. Source-layout rehearsal ACCEPT_RESULT: PASS 21/21, exit 0; full installed-layout rehearsal ACCEPT_RESULT: PASS 24/24, exit 0, registry restored.
- r9 directory now contains SHA256SUMS.txt (Setup.exe, ZIP, checklist, verify/install/uninstall scripts, UI and voice exes) and a copy of ACCEPTANCE-CHECKLIST.md. Clean-VM/another-PC install and publish are still outstanding.

## r10/r11: post-install verifier usability and review fixes (not published)

- Independent review found that the SFX deletes its extraction temp dir, so the checklist instruction to double-click the extracted `verify-install.bat` was impossible after install. `install.ps1` was changed to copy the verifier/uninstaller into `%ProgramFiles%\Wenshu` during install; the checklist now points to the installed copies.
- The same review found that the installed README still told users to run an uncopied `安装文枢输入法.bat`, and that the checklist wrongly expected a `bin\` subdir. r11 removes `README.txt` from the post-install copy whitelist (leaving the extraction instructions only in the package root), and the checklist now says core exe/dll are flattened directly into `%ProgramFiles%\Wenshu\`.
- `install.ps1` UTF-8 BOM (EF-BB-BF) restored for Windows PowerShell 5.1 Chinese-literal parsing. `verify-install.ps1` BOM remains restored from r9.
- r10 (intermediate, superseded): ZIP SHA-256 84FF719A235D176DDD5BEFCE8E26E3FE9DEA1AA878D3E166F356339798D0952E; Setup.exe SHA-256 E27174DF6C0506B2BFAF76A75F38C48C4D03C635812F076A7AAE9413820FD442.
- FINAL r11 ZIP: D:/VibeCoding/wenshu-package/out-verify-20261213-r11/WenshuIME-1.0.16.zip — 149,685,866 bytes, SHA-256 935949587031D445A12B4390960422002D78494C3EF78334EC6322785D03E34B; builder preflight lua 22/config 4/data 7, secret scan 171 clean, 243 entries.
- FINAL r11 SFX: D:/VibeCoding/wenshu-package/out-verify-20261213-r11/WenshuIME-1.0.16-Setup.exe — 138,539,738 bytes, SHA-256 A4D81F74ACFD5E4540DD79D1D1BB79F6545B92ECB41F77C3C220D555F532062D; 7z t 244 files OK.
- r11 SFX readback: STRONG_P_001=True, UI SHA 1A9491F7..., voice SHA A16D72BF..., VERIFY_P001=True, VERIFY_OLD_P003=False, INSTALL_BOM=True, POSTINSTALL_COPY_3=True, AUTOSTART_3=True, verifier/uninstaller present, `-Wait` elevation retained. Extracted-stage verifier rehearsal: `ACCEPT_RESULT: PASS 21/21`, `SELFCHECK_EXIT=0` under Windows PowerShell 5.1. Full installed-layout 24/24 evidence came from the unchanged r10 verifier; no host registry residue remained afterward.
- Clean-VM/another-PC install and publish are still outstanding. No source commit, push, or release was made.
## Default schema chain audit (r4/r3 payload, no defect found)

Checked whether an install could load a default/Weasel schema instead of 文枢 (a possible cause of "installed but it is not this software"):

- `user/default.yaml` has `config_version: '2026-02-06'` and `schema_list: [rime_ice, t9]`; `shared/default.yaml` has `config_version: '0.50'` and `schema_list: [luna_pinyin, bopomofo, ...]`. Rime picks the higher config_version from the user dir, so `rime_ice` is the active schema on a fresh install.
- `user/rime_ice.schema.yaml`, `rime_ice.custom.yaml`, `rime_ice.dict.yaml` all present. `rime_ice.custom.yaml` carries the icon patch (`schema/zhung_icon: zh.ico`, `schema/ascii_icon: en.ico`) and the full filter chain including `lua_filter@*predict_filter`.
- Conclusion: no schema-chain defect found. This is static config inspection; actual active schema on a fresh Windows install remains part of the clean-VM acceptance test.

## Binary dependency audit (r3 package, "no external runtime" check)

To back the "dependency-free install" claim with evidence rather than assertion, every PE binary in the r3 package bin/ and tools/ was inspected with `objdump -p` for its import table:

- `vmenu-settings.exe` (new UI) and `voice-overlay.exe` (new bubble): import only KERNEL32 / msvcrt / ntdll / bcryptprimitives / advapi32 / api-ms-win-core-synch / user32 / gdi32 / ole32 / oleaut32 / shell32 / propsys / winhttp / shcore-scaling — all Windows OS components. No MinGW/libgcc/libwinpthread, no MSVC redist, no Python.
- Bundled engine binaries `rime.dll`, `wenshu.dll`, `wenshux64.dll`, `WenshuServer.exe`, `WenshuDeployer.exe`, `WenshuSetup.exe`: the only non-obvious imports (`dbghelp.dll`, `bcrypt.dll`, `gdiplus.dll`, `d2d1.dll`, `DWrite.dll`) were each confirmed present in `C:\Windows\System32`; `rime.dll` is shipped inside the package bin/.
- Across all binaries: zero matches for `vcruntime*`, `msvcp1*`, `libgcc*`, `libwinpthread*`, `mingw*`, `msys*`, or `python*`.

Caveat: this is static import analysis, not a clean-VM run. Direct2D/DirectWrite/GDI+ require a Windows version that ships them (Vista+ / Win7+ respectively); minimum supported OS was not tested on a real fresh machine.


## Clean-VM capability check

This host has no Hyper-V (Microsoft-Hyper-V-All unavailable) and no Windows Sandbox/AppGuard, and no .vhdx/.vmdk/.vdi image was found. A real clean-OS install therefore cannot be performed here; the another-PC install test must be run by the user on a separate machine. Static install rehearsal (stubbed) and dependency audit are the strongest evidence obtainable locally.
## Uninstall rehearsal (r11 payload, isolated)

- Ran a rewritten copy of `scripts/uninstall.ps1` against a temporary `%ProgramFiles%\Wenshu` and `%APPDATA%\Wenshu`, with admin check, native `WenshuSetup.exe /u`, and process enumeration/stopping stubbed. Test-only registry values were written under `HKCU\Software\WenshuUninstallRehearsal`, never the real 文枢 keys.
- Result: program dir removed (`PROGRAM_GONE=True`), a marker file under the user dir preserved (`USER_KEPT=True`), test IME key removed (`TEST_IME_REMOVED=True`), and all three test Run values removed (`TEST_RUN_REMOVED=True`). Real `HKCU\Software\Wenshu\IME\RimeUserDir` stayed at `C:\Users\SeanWang\AppData\Roaming\Wenshu`; real Run keys stayed `<absent>`. Temporary layout and test key deleted afterward.
- Limitation: admin check, TSF unregister via WenshuSetup.exe /u, and process stop were stubbed; real uninstall on another PC is still part of acceptance.
## Not validated

- No Windows clean-VM install/upgrade/uninstall, TSF registration, signing/SmartScreen, or data retention test was run.
- No offline-ASR runtime test: the current release lacks the ASR server and model payloads.
- No ARM64 / x86 OS support check; no model download or cloud ASR request was made.
- No public release asset or source repository was changed.

## r12: review-r11-final remediation (not published)

Independent read-only review of the r11 packaging/verifier scripts found one major and several minor issues. All were fixed before this build:

- Deploy marker lifecycle: a successful `WenshuDeployer /deploy` now removes a stale `%APPDATA%\Wenshu\deploy-failed.txt`; r12's `repair-wenshu.ps1` also cleared it after WenshuServer started. That repair behavior was defective (a running process is not proof of deployment) and is superseded by the r13 fix below. An isolated rehearsal with a deliberately stale marker and stubbed native calls produced `MARKER_AFTER_SUCCESS=False`.
- Verifier false positives: autostart checks now require the registry value to contain the expected absolute path under the selected program directory, not just a file name. Negative rehearsal with all three values pointing to notepad.exe but containing matching file names produced `ACCEPT_RESULT: FAIL 20/24` and exit 1; correct full-layout rehearsal produced `ACCEPT_RESULT: PASS 24/24` and exit 0. Registry values and RimeUserDir were restored afterwards.
- Encoding: the UI brand-marker check now decodes both UTF-16LE and UTF-8, avoiding false negatives from UTF-8 literal strings in the compiled binary. UTF-8 BOM on `install.ps1` and `verify-install.ps1` was retained for Windows PowerShell 5.1.
- Build metadata: `build-info.json` now reports `sourceFileCount=241`, `sourceTotalBytes` and `generatedFiles=[SHA256SUMS.txt, build-info.json]` instead of claiming a file count that omitted generated files. SHA256SUMS intentionally covers the 241 source files only (a file cannot include its own hash).
- Packaging docs: `scripts/README.txt` updated to version 1.0.16 and 文枢-facing wording; historical threshold references in this file were kept accurate (older rounds used 0.003; current is 0.001).

Final r12 artifacts (superseded by r13): ZIP `D:/VibeCoding/wenshu-package/out-verify-20261213-r12/WenshuIME-1.0.16.zip` 149,686,170 bytes, SHA-256 `B5E956A1D5F505CDB9EE72D7E2E8DA7959A2061D84EBEAD0FEA400B961748464`; SFX `D:/VibeCoding/wenshu-package/out-verify-20261213-r12/WenshuIME-1.0.16-Setup.exe` 138,555,803 bytes, SHA-256 `7E5BA475BC6AAE3C5C5D894D154617D68EC5985E301A4F5E4FAF4D402C484689`. 7z integrity: 244 files OK. Source-layout verifier: PASS 21/21 exit 0. Full installed-layout verifier: PASS 24/24 exit 0. UI 1A9491F7 and voice A16D72BF unchanged. Not installed on another PC and not published.

## r13: review-r12-final remediation (not published)

Independent read-only review of r12 found no Critical issue and four actionable items. All were fixed before this build:

- **Major — repair could clear the only failure signal without deploying.** `repair-wenshu.ps1` previously deleted `%APPDATA%\Wenshu\deploy-failed.txt` merely because a `WenshuServer` process existed. It now stops the server, runs `WenshuDeployer.exe /deploy`, clears the marker only when the deployer exit code is exactly 0, and otherwise rewrites the marker with the failure time and exit code. Process presence is never treated as deployment success. Behavioral test with a compiled stub deployer: success run `MARKER_AFTER_SUCCESS=False`; forced exit 1 run `MARKER_AFTER_FAILURE=True`.
- **Minor — autostart verifier accepted suffix lookalikes.** The r12 check used substring/IndexOf, so `VoiceOverlay.exe.bak` could pass when `VoiceOverlay.exe` existed. r13 parses the actual launch target (`-File` for the watcher, first quoted/token path otherwise), resolves it with `GetFullPath`, and requires case-insensitive equality with the expected absolute path. Negative full-layout rehearsal with `WenshuVoiceOverlay = "...\VoiceOverlay.exe.bak"` produced `FAIL: AUTOSTART_VOICE` and `ACCEPT_RESULT: FAIL 23/24`, exit 1; correct values produced `PASS 24/24`, exit 0.
- **Minor — r12 release-note ZIP hash typo.** `docs/RELEASE-NOTES-r12.md` had `5E956...`; the actual value is `B5E956...`. Corrected.
- **Minor — README paths/version stale.** `README.md` said `%APPDATA%\Rime` in three places and called the local package r11; it now uses `%APPDATA%\Wenshu` and version-neutral wording.

Final r13 artifacts: ZIP `D:/VibeCoding/wenshu-package/out-verify-20261213-r13/WenshuIME-1.0.16.zip` 149,686,748 bytes, SHA-256 `7C77969662ACD7D47439DBB5E34E1D8D928B097CC1773C6DADE5233394A3D049`; SFX `D:/VibeCoding/wenshu-package/out-verify-20261213-r13/WenshuIME-1.0.16-Setup.exe` 138,554,593 bytes, SHA-256 `6E9B09C6A83A8F7D994498405A1C9A30CC57C2B343A1F7F8B88080C03A7625B3`. 7z integrity: 244 files OK. Packaged `verify-install.ps1` has UTF-8 BOM and parses under Windows PowerShell 5.1. Source-layout verifier: PASS 21/21 exit 0. Full installed-layout verifier: PASS 24/24 exit 0, with HKCU RimeUserDir and the three Run values temporarily pointed at the temp layout and restored. Negative `.bak` autostart test: FAIL 23/24 exit 1 as intended. UI 1A9491F7 and voice A16D72BF unchanged; STRONG_P=0.001. Not installed on another PC and not published.
