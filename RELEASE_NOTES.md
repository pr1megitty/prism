## PR1ME 0.20.3

### Fixed
- **Android: some MKV films went back to the start on every seek**, and could not resume where you left off.
  Their seek index is listed in a less common way, which the player now understands.
- **iPhone and Windows: sound but a black picture.** When the player drops the picture, PR1ME now turns it back
  on by itself, the second time without hardware decoding.
- The diagnostics keep the last video error on screen.

The seeking fix is tested on the Android emulator. The picture repair is not yet tested on an iPhone.

### Updating on Android
- From 0.18.0 or later: install over it, nothing is lost.
- From 0.17.0 or older: uninstall the old version first, one last time.

### Downloads
- Windows: `PR1ME-Setup-0.20.3.exe` (installer) or `PR1ME-v0.20.3-windows-x64.zip` (portable)
- Android: `PR1ME-v0.20.3-android.apk`
- iPhone and iPad (iOS 15 or later): `PR1ME-v0.20.3-ios-unsigned.ipa`, installed with Sideloadly,
  AltStore or SideStore
