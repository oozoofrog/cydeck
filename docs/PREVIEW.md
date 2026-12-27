# Cydeck Swiftal preview

Run `scripts/preview.sh` from the Cydeck repository on the Mac. It builds the `CydeckPreview` scheme in `Cydeck.xcodeproj` with `xcodebuild` and starts `CydeckPreview.app/Contents/MacOS/CydeckPreview --share`. The preview links `CydeckCore.framework` and `CydeckMenu.framework`, excludes the production entry point, and owns the entire preview window. The shipping app does not publish a preview.

**Running this script allows paired Design Studio devices to view and control the preview while its window is open.** The default low-load cycle uses synthetic readings. Selecting **This Mac** lets the viewer read live hardware data, process information and recent activity. Close the preview window to end sharing. For a local-only session, launch the built executable without `--share`.

In a viewer that supports Swiftal target discovery, select this project and **Cydeck · Panel & HUD**. The three rows inside the transmitted surface select the source, the low-load state, and the theme or panel/HUD mode. Choosing a state switches to the low-load demo. **Cycle** resumes automatic changes. The Mac window also has local tools for size, transition, update and numeric-change experiments.

## Local discovery contract

The preview and viewer use the current user’s private directory `~/Library/Application Support/design-workbench/SwiftalPreviews/` (mode `0700`).

1. The preview publishes `<UUID>.json` with the canonical `projectDir`, `targetId` (`panel`), `targetName` and `pid`. Discovery opens no network listener.
2. On selection, the Mac viewer atomically renames the offer to `<UUID>.request`. Only the successful claimant continues.
3. Swiftal creates a loopback invitation for the visible surface. The preview writes its one-time `port` and `key` to `<UUID>.reply`. The viewer consumes the reply through its paired connection and removes both request and reply. Keep keys out of logs.
4. On disconnect or failure, the preview cleans up the files and advertises a new UUID while sharing remains enabled.

## Verification

From the repository root, run the preview tests with

```sh
eyebuild lock "cydeck-preview" -- xcodebuild test \
  -project Cydeck.xcodeproj \
  -scheme Cydeck \
  -only-testing:CydeckPreviewTests \
  -destination 'platform=macOS' \
  -derivedDataPath /Volumes/InternalFast/build/cydeck/preview
```

The tests cover menu taps in English and Korean at 320 and 380 points, both themes, the HUD, and a real Swiftal loopback session. Set `CYDECK_PREVIEW_SNAPSHOTS` to an existing directory to export the menu images.
