## PR1ME 0.16.6

### Fixed
- **Smoother scrolling on Home (Windows, Android and iPhone).** An animated profile picture
  made the whole Home page repaint on every frame of the animation; now it only redraws its
  own small circle. Hidden tabs no longer keep animating in the background, and rows no longer
  reload from the server when you scroll back up.
- **The app goes back to portrait when you close the player.** On phones every page stays
  upright, whichever way you hold the phone. The player stays landscape and turns between the
  two landscape sides.

### New
- **PR1ME server suggestion on sign-in.** Under Server address, tap "PR1ME server" to fill in
  http://jellyfin.pr1me.lol.

### Changed
- No scrollbars on Windows. Scroll with the wheel or drag with the mouse.

### Unchanged
- Still direct play: the server sends the file as it is, nothing is transcoded.

### Downloads
- Windows: `PR1ME-Setup-0.16.6.exe` (installer) or `PR1ME-v0.16.6-windows-x64.zip` (portable)
- Android: `PR1ME-v0.16.6-android.apk`
- iPhone and iPad (iOS 15 or later): `PR1ME-v0.16.6-ios-unsigned.ipa`, installed with Sideloadly,
  AltStore or SideStore
