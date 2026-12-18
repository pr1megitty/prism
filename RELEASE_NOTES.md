## PR1ME 0.13.0

### Player
- **Settings panels no longer change the volume.** The panels used to sit inside the video's
  swipe area, so a swipe on a part of a panel that does not scroll turned into the volume or
  brightness gesture. A double tap could also seek, and every tap in a panel waited 300 ms.
  Panels are now their own layer. Swipes on the video work as before.
- **Panels scroll on small screens.** On a landscape phone the Subtitles/Audio panel ran 156 px
  past the bottom of the screen and could not be scrolled. Timing, Appearance and Quality had
  the same problem. Every panel page now fits or scrolls.
- **Compact controls on phones.** Smaller title, buttons and margins, and a smaller seek-bar
  area, so more of the picture shows. Buttons keep a 40 dp touch size. Tablets and PCs are
  unchanged.

### Android playback
- ExoPlayer's video surface now uses Flutter's **Hybrid Composition++** (SurfaceControl) on
  Android 14+ phones with Vulkan. The older mode ran Flutter's drawing on the UI thread and
  copied every frame through an extra full-screen layer above the video. Older phones keep the
  previous mode.
- In "Original" (fit) mode the video surface is no longer wrapped in a clip.

### Windows playback
- **Less banding and blocking in fast or dark scenes.** media_kit ships phone settings on every
  platform: bilinear scaling and **no dithering**. A 10-bit picture was cut to 8 bits with no
  dither. Windows now renders with dithering, spline36/mitchell scaling and linear downscaling,
  close to a stock mpv setup such as Jellyfin Media Player. Hardware decoding uses `auto-safe`
  (D3D11VA first).

### Home
- Smaller menu button (32 dp disc, 48 dp touch area) and a narrower menu drawer.
- "Continue watching" no longer leaves an empty band under the cards: rows of wide cards show
  movies wide too, using the movie's backdrop.

### Builds
- Flutter is pinned to 3.50.2 in CI, the Windows mpv build is pinned (`20261210`), and
  `pubspec.lock` now pins the ExoPlayer plugin. Before this, all three changed from build to build.
- Releases are created as **drafts**, with the installer attached. Publish a draft after
  testing it on a device.

### Known gaps
- Android frame pacing has not been measured on a phone for this release. Before you publish,
  play a 4K HDR and a 1080p file on the phone and turn on Diagnostics.
