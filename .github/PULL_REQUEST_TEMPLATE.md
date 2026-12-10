## Problem and change

<!-- Explain the problem and resulting behavior. Link an issue if relevant. -->

## Validation

<!-- List checks performed and their results, including any checks not run. -->

- [ ] `xcodebuild test -project SnapClip.xcodeproj -scheme SnapClip -destination "platform=macOS,arch=$(uname -m)"`
- [ ] `xcodebuild build -project SnapClip.xcodeproj -scheme SnapClip -configuration Release -destination "platform=macOS,arch=$(uname -m)"`
- [ ] Live Finder Quick Action check (`./Scripts/install.sh` + copy/paste test if applicable)
