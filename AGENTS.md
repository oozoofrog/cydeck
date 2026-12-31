# Cydeck — Agent Working Guide

Cydeck (`Cydeck.app`, `CydeckMenu`, `cydeck`, `CydeckCore`) is a pure-Swift macOS hardware monitor, X-Ray Metal HUD, and `<4 KiB` local MCP server for AI coding agents.

## Xcode project maintenance

- Never install or run XcodeGen, including version checks, wrappers, or indirect invocations. This applies to macOS and iPhone projects.
- Create and maintain projects through Xcode or its MCP tools. Do not hand-edit `project.pbxproj` or bypass the machine's project guard.

## Graphics & UI Context (Read Before UI/Graphics Work)

- **Architecture & component map**: `docs/design/GRAPHICS_CONTEXT.md`
- **Deus Ex Machina theme**: `docs/design/DEUS_EX_MACHINA.md` (baroque, automata, mechanical engineering, steampunk), then `docs/design/DEUS_EX_BOARD.md`
- **Machine-readable design tokens**: `docs/design/tokens.json` (canonical source: `CydeckMenu/Theme.swift`)
- **Authoritative rendering ADR**: `docs/adr/0014-swiftal-pure-metal-and-gpu-motion.md` (supersedes ADR 0002 and ADR 0003)
- **Visual mockups & icon reference**: `docs/design/mockups/cydeck-seamless-flow.html` (selected Concept B full-flow interactive prototype), `docs/design/mockups/cydeck-seamless-flow.png`, `docs/design/mockups/implants-concepts.html`, `docs/design/mockups/cyberpsychosis-vfx-studio.html`, `docs/design/CYBERPSYCHOSIS_VFX_CATALOG.md`, `Cydeck/AppIcon.png`, `scripts/make-icon.swift`

## Non-Negotiable UI/Graphics Invariants

1. **Pure Swiftal 0.27.1 Metal**: All Main Panel and Overlay HUD UI renders inside `SwiftalHostView` with `SwiftalMetalContext.shared()`. Do not reintroduce SwiftUI panels or offscreen widget image caches. The one exception is the standard settings window (`CydeckMenu/SettingsWindow.swift`, ADR 0016).
2. **Zero-layout GPU motion**: Fan rotors, CRT effects, procedural loops, scrolling, and sparkline streams run on the GPU with `0` animation-induced layout passes and `0` main-thread animation timers.
3. **No animation shedding at 100% CPU**: `HighLoadPolicy` throttles only process-table scans; never disable or degrade animations for CPU load. Respect visibility/occlusion, sleep, and `Reduce Motion`.
4. **0-byte hidden-host GPU retention**: Closing or hiding any host must detach its `SwiftalHostView` and release recreatable Metal resources to `0 bytes`.
5. **Single shared-component implementation**: Keep HUD, Main Panel, and hover morph visuals unified in `CydeckMenu/SwiftalSharedComponents.swift`, `OverlayHost.swift`, and `SwiftalMorphOverlay.swift`.
6. **EN/KO parity**: Keep `CydeckMenu/Resources/en.lproj/Localizable.strings` and `ko.lproj/Localizable.strings` key-identical and non-clipping at both `320pt` and `380pt`.
7. **Swift Concurrency only**: Do not use locks (`NSLock`, `OSAllocatedUnfairLock`, `Mutex` or similar), Dispatch (`DispatchQueue`, `DispatchSemaphore`, `DispatchSource` or similar) or hand-made threads, in sources, tests and scripts. Confine state to an actor or the main actor; use `TaskLane` when jobs must keep their order, `KernelEvents` for kqueue and signals, and `Descriptor` for pipes. `LockLintTests` fails on the first use.

## Build & Verification

- Submit videos that need user review to the RemoteDebug review inbox with `remotedebug_review_request`. Reuse the same `source_bot` and `item_id` for revisions of the same video.
- For each Paseo review, including every revision, run `python3 scripts/review-notify.py` and pass its JSON object as `notify` to `remotedebug_review_request`. The MCP server can lack the shell's session environment. Confirm Paseo push in `deliveryGuidance`. If a review has no push target, use its revision-specific `rd review-wait` and forward the decision once to the originating session with `paseo send --behavior queue --no-wait`. Never poll or resubmit just to register a listener.
- Use Xcode MCP first (`Cydeck.xcodeproj`), or `eyebuild` with `/Volumes/InternalFast/build/cydeck/...` for CLI builds and tests.
- The shared `Cydeck` scheme holds the three test targets (`CydeckCoreTests`, `CydeckMenuTests`, `CydeckPreviewTests`). They have no scheme of their own. `-only-testing` selects suites, so it leaves out tests outside a suite, such as those in `PanelTests.swift`. Run the whole scheme to include them.
- Run graphics/UI regression suite:
  `eyebuild lock "unit" -- xcodebuild test -project Cydeck.xcodeproj -scheme Cydeck -destination 'platform=macOS' -derivedDataPath /Volumes/InternalFast/build/cydeck/unit -parallel-testing-enabled NO -only-testing:CydeckMenuTests/CRTTransitionTests -only-testing:CydeckMenuTests/CyberStrainTests -only-testing:CydeckMenuTests/HighLoadResponsivenessTests -only-testing:CydeckMenuTests/LocalizationTests -only-testing:CydeckMenuTests/MacAnatomyAndCRTHostTests -only-testing:CydeckMenuTests/MenuBarPresentationTests -only-testing:CydeckMenuTests/OverlayHUDTests -only-testing:CydeckMenuTests/PanelLifecycleTests -only-testing:CydeckMenuTests/PanelTests -only-testing:CydeckMenuTests/ProcessModuleTests`

## APNs transition

For an official release, keep both old update routes working until the owner ends the transition. The 1.19.1 and 1.21.1 clients use the SSE announcement and JSON fallback at `/v1/releases`. Keep the published 14.0 bridge at `v1.19.1` and put the macOS 26.0 release in `next`. The new client only reads metadata and images from GitHub. A silent push triggers a check and cannot authorize installation.

1. Run `python3 -B -m unittest discover -s scripts/Checks -p 'test_*.py' -v` and the unfiltered Cydeck scheme. Do not add APNs entitlements to ad-hoc, Debug or Test signing. For the notarized build set `CYDECK_PROVISIONING_PROFILE` to an absolute path to the Developer ID production profile for `HY47J4787Q.com.oozoofrog.cydeck`. The signing identity must be its certificate SHA-1. Verify both architectures and the embedded profile before distribution.
2. Deploy `scripts/release-server.py`, `scripts/release_feed.py` and `scripts/apns_push.py` together to `~/Library/Application Support/Cydeck/ReleaseServer/`. Preserve `devices.sqlite3` (0600). The user LaunchAgent `com.oozoofrog.cydeck.release-server` runs the absolute Python 3 executable with `-I -B` and the absolute server script path. Set `CYDECK_APNS_KEY_PATH` to the absolute path of the private 0600 .p8 outside the repository and `CYDECK_APNS_KEY_ID` to the ten-character key ID for team HY47J4787Q in the agent environment. Optional `CYDECK_APNS_DB` overrides the database path. Each rolling hour allows 10 new tokens per IPv4 address or IPv6 /64 (`CYDECK_APNS_MAX_NEW_PER_IP_PER_HOUR`) and 2,000 overall (`CYDECK_APNS_MAX_NEW_PER_HOUR`) by default. Existing registrations can refresh after either limit. Leave `CYDECK_APNS_ALLOW_SANDBOX` unset in production. Only isolated development servers should set it to `1`. Confirm `/usr/bin/curl --version` reports HTTP2 and `/usr/bin/openssl version` works. Never log or commit keys, JWTs or tokens.
3. In the release tunnel’s `tunnel.yml`, restrict the hostname to this ingress and retain the final 404 catch-all. Validate the ingress before reloading `com.oozoofrog.cydeck.release-tunnel`. Reload the release-server LaunchAgent with the new environment. Only Cloudflare and trusted local callers should reach the loopback listener.

   ```yaml
   - hostname: cydeck-updates.oozoofrog.dev
     path: ^/v1/(releases|apns/register|apns/unregister)$
     service: http://127.0.0.1:48562
   - service: http_status:404
   ```

4. Before pushing, confirm `curl -fsS -H 'Accept: application/json' http://127.0.0.1:48562/v1/releases` matches the published dual feed and check the public URL with both JSON and `Accept: text/event-stream`. Verify registration and removal with a signed test install. A stale, offline or incompatible transition server blocks publication. Missing APNs credentials leave SSE/JSON running but disable sending. Resolve the warning before shipping. From the deployed directory use `python3 -I -B apns_push.py --dry-run --version 1.22.0 --minimum-system-version 26.0` with the actual numeric release version and database to count recipients without contacting Apple.
5. After publication, `scripts/publish-release.sh` signals the user job with SIGUSR1. Verify the refreshed JSON equals the GitHub asset, SSE announces the nested version, and a signed client receives the silent push and checks GitHub. Inspect aggregate status and reason counts. The sender retries 429 and 5xx once. It sends first to tokens previously accepted by APNs. Only the unproven phase stops after a batch if at least half of 20 or more HTTP replies in that phase are BadDeviceToken. Investigate registration quality and environment selection before retrying. For a retry, run the same sender command without `--dry-run` in the agent environment. Successful deliveries for the same registration and version are skipped. If the signal fails after GitHub publication, refresh the job without recreating the release.
6. Retire SSE only after at least one verified upgrade opportunity from both legacy builds on compatible Macs, an announced migration window and explicit owner approval. Remove the legacy ingress alternative, server GET handler and publication dependency on that route together. Keep both registration paths, the GitHub dual feed and the server refresh signal for APNs.

## Release Trigger (`ship`)

When the owner says **`ship`** (optionally with a version such as `ship v0.12.0`), execute that release end-to-end without re-asking.

1. **Choose the release.** During the APNs transition reuse the published bridge and follow the runbook above. For initial bridge setup only, release the macOS 14 bridge first from `oozoofrog/cydeck-bridge`, based on `v1.19.0`. Keep its 14.0 deployment target and unset `CYDECK_BRIDGE_TAG`. Use `main` for macOS 26+ releases. The first 26-only version must be a minor release above the bridge. Otherwise use the requested version, defaulting to the next patch for fixes or the next minor for features.
2. **Prepare the release branch.** Check the target diff and preserve unrelated local files. Pass Core (`ToolCatalogTests`, `ExternalDevicesTests`, `ResponseBudgetTests`), Menu regressions, updater suites and release feed checks. Bump the version and increment `CFBundleVersion` in `Cydeck/Info.plist`. Update `CydeckVersion.current` in `CydeckCore/MCPServer.swift` and align `README.md`, `docs/index.html` and `server.json` with the release. Commit locally.
3. **Before pushing either branch or tag**, for every 26+ release verify that the lower bridge tag is public with a standalone macOS 14 feed. During transition complete the APNs preflight above. Export `CYDECK_BRIDGE_TAG=v1.19.1` and keep it set through both release scripts. For either release run `python3 -B scripts/release-manifest.py --preflight Cydeck/Info.plist` before pushing. Never replace a live dual feed with a standalone bridge.
4. **Publish the selected release.** Push the chosen branch to origin, create the annotated tag `v<ver>` on the release commit and push that tag. Export `CYDECK_PROVISIONING_PROFILE` with the absolute path of the Developer ID production push profile before running `scripts/release-dmg.sh v<ver> /Volumes/InternalFast/build/cydeck/release-v<ver>` for the arm64 and x86_64 build, inside-out Developer ID signing, notarization and stapling of both app and DMG, `spctl`, `syspolicy_check` and SHA-256. Run `scripts/publish-release.sh v<ver> /Volumes/InternalFast/build/cydeck/release-v<ver> <notes-file>` to publish the DMG, MCPB and `cydeck-update.json` dual feed together on GitHub Releases.
5. **Verify the public artifacts.** Check the downloadable DMG and MCPB against the staged checksums. From the repository root, set `ver` to the numeric release version without the leading `v` and run the check below. It validates the public JSON and image metadata, including the published outer bridge when `next` is present.

   ```sh
   PYTHONPATH=scripts python3 -B - "/Volumes/InternalFast/build/cydeck/release-v${ver}/cydeck-update.json" <<'PY'
   import json, os, sys
   from pathlib import Path
   from release_feed import published
   feed = published()
   assert feed == json.loads(Path(sys.argv[1]).read_bytes())
   bridge = os.getenv("CYDECK_BRIDGE_TAG")
   assert ("next" in feed) == bool(bridge)
   if bridge:
       assert feed["tag_name"] == bridge
   print(feed["tag_name"], feed.get("next", {}).get("tag_name"))
   PY
   ```

   After verifying the bridge, commit its version and DMG and MCPB links on `main`. Update `README.md` and `docs/index.html` with the tagged links and `server.json` with the bridge version. Keep macOS 14+ and push `main`. Leave the app version and build number on `main` unchanged in that commit.
6. **Homebrew and local verification.** Update `Casks/cydeck.rb` in `oozoofrog/homebrew-tap` with the version and SHA-256. Keep macOS 14 for the bridge. Set the cask minimum to macOS 26 for the first 26-only release. Push the tap, run `brew update && brew upgrade --cask oozoofrog/tap/cydeck` (or reinstall the cask), launch `/Applications/Cydeck.app`, then verify the running CydeckMenu PID and `cydeck version`.
