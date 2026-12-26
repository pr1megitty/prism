## PR1ME 0.19.3

### Voice chat
- **Voice keeps working after a video.** On iPhone, closing a video switched the microphone off until you
  left and joined again. PR1ME now opens it again by itself.
- **A lost connection comes back.** After a network break, voice used to give up while still showing you as
  joined. It now keeps trying, and restarts a microphone or speaker that stopped.
- **Voice volume:** a slider in the team panel for how loud the others are. The movie keeps its own volume.
- On Windows, the movie is no longer turned down while you are in voice.
- Uses far less data while nobody talks.

### Watching together
- **People in a browser can join when you play in PR1ME.** They get the popup like everyone else. This
  needs the [Watch Team](https://github.com/pr1megitty/jellyfin-watch-team) plugin 1.3 on your server.

### Good to know
- The iPhone fix has not been tried on a real iPhone yet. Please report how it goes.

### Updating on Android
- From 0.18.0 or later: install over it, nothing is lost.
- From 0.17.0 or older: uninstall the old version first, one last time.

### Downloads
- Windows: `PR1ME-Setup-0.19.3.exe` (installer) or `PR1ME-v0.19.3-windows-x64.zip` (portable)
- Android: `PR1ME-v0.19.3-android.apk`
- iPhone and iPad (iOS 15 or later): `PR1ME-v0.19.3-ios-unsigned.ipa`, installed with Sideloadly,
  AltStore or SideStore
