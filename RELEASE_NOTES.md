## PR1ME 0.14.0

### Android: a native player, built like Swiftly
- **ExoPlayer now runs natively and draws straight to the screen.** The video is a native
  SurfaceView *behind* a transparent Flutter layer, the way native player apps are built.
  Video frames no longer pass through Flutter's platform-view composition, on every Android
  version (older phones such as the Galaxy A51 included).
- **EAC3, AC3, DTS and TrueHD play in ExoPlayer.** Most budget phones (Oppo A5x, Galaxy A51)
  have no decoder for these, so ExoPlayer used to find "no sound" and hand the file to mpv. On
  10-bit video mpv then copied every frame back to memory, which caused the stutter. Prism now
  bundles Jellyfin's FFmpeg **audio** decoder (GPL-3.0). The video stays on the phone's
  hardware decoder.
- **AV1** plays in ExoPlayer on phones with a hardware AV1 decoder. Other phones keep mpv.
- **Diagnostics** show the real decoders and dropped frames, for example
  `decoder=c2.mtk.hevc.decoder audio=ffmpegLavc-eac3 dropped=0`.
- When ExoPlayer can't open a file, the fallback to mpv now continues from the resume point
  instead of 0:00. Before this fix, the failed start also reset the resume point on the server.

### Subtitles
- **"Large" is large again.** media_kit shrank mpv's subtitles by about 0.37 on phones (on top
  of Prism's own sizing), so they came out around 7 dp. Subtitles are now sized from the screen
  height: about 20 dp at Normal and about 26 dp at Large on a landscape phone, the same in both
  engines. They ignore the app-wide text-size setting.
- Subtitles move up above the seek bar while the controls are showing.

### Licence
- Prism is now licensed under **GPL-3.0** (see LICENSE), as required by the bundled FFmpeg
  decoder.

### Tested
- On an Android 14 emulator: the native video layer with the Flutter controls on top, the black
  letterbox bars, AC3/EAC3 decoding through FFmpeg, Opus, AV1, subtitles, Skip intro,
  Diagnostics, and the fallback to mpv with the resume point kept.
- Not yet tested on a real phone for smoothness. Please try it with Diagnostics on.
