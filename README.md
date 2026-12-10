# SnapClip

Native macOS Finder Quick Action (`SnapClip.app` + `CopyAsImageAction.appex`) built with Apple's native `ImageIO` and `CoreImage` (Metal) frameworks: copy camera RAW, JPEG, PNG, HEIC, or WebP images to the clipboard as sRGB images **without ever upscaling smaller images**.

## Features

- **Single Finder Quick Action (`Copy as Image`)**: Sandboxed `com.apple.services` extension sharing settings with `SnapClip.app` via App Group (`cloud.fdkevin.snapclip.shared`).
- **Configurable Defaults in `SnapClip.app`**:
  - **Resolution**: `FHD (1920 px)` *(default)*, `4K (3840 px)`, or `Original`.
  - **RAW Files**:
    - `Preview Only` *(default)*: uses the embedded preview; decodes full RAW only if unavailable.
    - `Preview First`: uses the embedded preview when it meets the target size; otherwise decodes full RAW.
    - `Full RAW`: always decodes the full RAW image.
- **Hybrid `ImageIO` + Metal `CIRAWFilter` Pipeline**: Uses `ImageIO` for fast embedded RAW previews and non-RAW images, and GPU-accelerated `CIRAWFilter` (`CoreImage`) for full RAW decoding and sRGB conversion. Detects format by content (`CGImageSourceGetType`), downscales without upscaling, bakes EXIF orientation, preserves PNG when alpha is present, and writes encoded images directly to `NSPasteboard` in memory.

## Requirements

- macOS 15.0 or later

## Build, Test & Install

```bash
xcodebuild test -project SnapClip.xcodeproj -scheme SnapClip -destination "platform=macOS,arch=$(uname -m)"
./Scripts/install.sh
```

Installs `SnapClip.app` into `~/Applications/SnapClip.app` and registers `Copy as Image` in Finder Quick Actions.

## Contributing & License

- See [CONTRIBUTING.md](CONTRIBUTING.md), [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md), and [SECURITY.md](SECURITY.md).
- Released under the [MIT License](LICENSE).
