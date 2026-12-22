## PR1ME 0.16.7

### Fixed
- **Seek previews work again.** Dragging or hovering on the seek bar showed an empty box on
  servers with legacy authorization turned off. PR1ME now asks for the pictures the way those
  servers accept. A video still needs preview images on the server: turn on "Enable trickplay
  image extraction" for its library, then run "Generate Trickplay Images".
- On phones, the time left no longer breaks onto two lines for videos over an hour.

### Unchanged
- Still direct play: the server sends the file as it is, nothing is transcoded.

### Downloads
- Windows: `PR1ME-Setup-0.16.7.exe` (installer) or `PR1ME-v0.16.7-windows-x64.zip` (portable)
- Android: `PR1ME-v0.16.7-android.apk`
- iPhone and iPad (iOS 15 or later): `PR1ME-v0.16.7-ios-unsigned.ipa`, installed with Sideloadly,
  AltStore or SideStore
