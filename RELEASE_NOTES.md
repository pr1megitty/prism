## PR1ME 0.19.1

### New: voice chat in Watch Team
- **Talk while you watch.** Tap the microphone beside the people icon in the player, or **Join voice** on
  the Watch Team page. Tap again to mute.
- **See who is there:** who is in voice, who is muted, and a ring around whoever is talking.
- **Works together with browsers.** Up to 8 people in one voice chat.
- On phones the microphone turns off when you leave the app, and voice comes back when you return.

It needs the [Watch Team](https://github.com/pr1megitty/jellyfin-watch-team) plugin on your Jellyfin
server, version 1.2 or later. Admins can switch voice chat off in Settings > Admin > Watch Team.

### Good to know
- PR1ME asks for the microphone the first time you join voice, and uses it only there.
- Use headphones, or the others may hear your movie.
- Sound goes straight between members, who can technically see each other's internet address.
- On some networks, often mobile data, voice needs a TURN relay. An admin can add one in the plugin's
  settings.
- The Android app is about 36 MB larger, for the calling library.
- Voice is new on iPhone and has not been tried on a real one yet. Please report how it goes.

### Updating on Android
- From 0.18.0 or later: install over it, nothing is lost.
- From 0.17.0 or older: uninstall the old version first, one last time.

### Downloads
- Windows: `PR1ME-Setup-0.19.1.exe` (installer) or `PR1ME-v0.19.1-windows-x64.zip` (portable)
- Android: `PR1ME-v0.19.1-android.apk`
- iPhone and iPad (iOS 15 or later): `PR1ME-v0.19.1-ios-unsigned.ipa`, installed with Sideloadly,
  AltStore or SideStore
