## PR1ME 0.20.0

### Search and collections
- **Search results go sideways**, one row for each kind, so everything is in reach without a long scroll. With a
  mouse, arrows show while there is more.
- **Seerr collections show up in search.** Open one to see every film in it and request what is missing.
- **Collections have their own page**: picture, years, length, genres, how much you have watched and a
  description. Play goes on with the film you are in the middle of, or the next unwatched one.
- **Collections are always in release order.** The sort and filter buttons inside a collection are gone.

### Fixed in the player
- **Leaving a video while it still loads no longer loses your place.**
- **A lost connection says so and goes on by itself** at the same spot, instead of loading forever. If the
  video still does not load, there is a Try again button.
- A dropped connection on Windows could count as the end of the video, and a series could move on to the next
  episode. The iPhone app uses the same player.
- **Subtitle files next to a video** (.srt, .ass) are in the subtitle menu, and your preferred language turns on
  by itself.

Tested on Windows and an Android emulator, not yet on an iPhone. Please report how it goes.

### Updating on Android
- From 0.18.0 or later: install over it, nothing is lost.
- From 0.17.0 or older: uninstall the old version first, one last time.

### Downloads
- Windows: `PR1ME-Setup-0.20.0.exe` (installer) or `PR1ME-v0.20.0-windows-x64.zip` (portable)
- Android: `PR1ME-v0.20.0-android.apk`
- iPhone and iPad (iOS 15 or later): `PR1ME-v0.20.0-ios-unsigned.ipa`, installed with Sideloadly,
  AltStore or SideStore
