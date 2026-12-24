## PR1ME 0.18.0

### Android: uninstall the old version one last time
Earlier versions were each signed with a different temporary key, so phones refused to update them.
From 0.18.0 every version has the same permanent key. Uninstall the old PR1ME, install this one and
sign in again. **After that, new versions install straight over the old one.**

### Faster
- **Player buttons answer at once.** On phones every tap used to wait about a third of a second to see
  if it was a double tap. Play, pause, subtitles, episodes and playback now react to the tap itself.
- **Quicker skipping.** Pressing +10 several times adds up, keep tapping the side of the screen to skip
  further, and on Android going back a few seconds no longer downloads that part again.
- **Home opens with content.** It shows what it had last time straight away, then updates in place. No
  more dark page when you start the app or come back from a video.
- **Windows starts smoothly.** Much less work at launch, so buttons respond from the first moment.
- Pictures are kept on the device, and connections to the server are reused.

### Fixed
- Home could stay empty after a bad connection. It now tries again by itself, and says so if the
  server can't be reached.
- Pressing pause while a video was buffering did nothing on Android.
- Signing out now also ends the sign-in on the server and disconnects Seerr.
- If the server moves from http to https, PR1ME follows and stays signed in.

### New
- Privacy policy and Licences, under Settings > About.
- A simpler sign-in page. Type your server address; https is tried first.

### Downloads
- Windows: `PR1ME-Setup-0.18.0.exe` (installer) or `PR1ME-v0.18.0-windows-x64.zip` (portable)
- Android: `PR1ME-v0.18.0-android.apk`
- iPhone and iPad (iOS 15 or later): `PR1ME-v0.18.0-ios-unsigned.ipa`, installed with Sideloadly,
  AltStore or SideStore
