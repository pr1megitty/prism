## PR1ME 0.15.0

### Subtitles you can place yourself
- **Height and Size sliders.** The Bottom/Higher choice is replaced by a Height slider (from the
  bottom edge up to 45% of the picture) and Size is now a slider from 60% to 200%. Both are in the
  player (Subtitles > Appearance) and in Settings > Subtitle appearance, and change the picture live.
- **Windows: subtitle position works.** media_kit's subtitle view kept the padding it was first
  built with, so changing the position (and lifting the text above the controls) never reached
  the mpv player. Prism now draws mpv's subtitles itself, the same way as on Android.
- Styles saved by older versions carry over (Higher becomes 15%).

### Separate server defaults for phones and computers
- Admins set the **default subtitle style twice**: one for computers and one for phones (switch at
  the top of Settings > Default subtitle style). Phones without their own default use the computer
  one. The preview shows how big the text will be on that kind of screen.

### Weekly Leaderboard
- **New Top tab** between Requests and History: this week's ranking from the server's
  [Weekly Leaderboard](https://github.com/pr1megitty/jellyfin-weekly-leaderboard) plugin, with the
  podium, your own place and the gap to the next rank, who is watching live, the reset countdown
  and last week's champion. Times count up live. Servers without the plugin get a short note.

### Diagnostics for everyone
- The Diagnostics switch in the player's settings panel is no longer admin-only.
