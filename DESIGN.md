# PR1ME design system

The confirmed visual direction for PR1ME ("projection room"). Visual only: the Jellyfin API,
both playback engines (mpv through media_kit, ExoPlayer through platform channels), `settings.dart`,
`server_config.dart`, Seerr and cast logic are not changed by it.

Tokens live in `lib/theme.dart`. Screens read them from there, never as raw hex or sizes.

## Direction

A near-black canvas, the artwork carries the colour, one accent marks state, condensed display
titles, crisp artwork corners. No blur, no decorative gradients (only the scrims that keep text
readable over artwork), no hover glow.

## Colour

| Token | Default | Notes |
|---|---|---|
| canvas | `#09090C` | Server `--pr1me-bg-color` overrides it; HSL lightness capped at 12 % |
| surface 1 / 2 / 3 | canvas + 1 / 1.75 / 2.5 steps of white | Step = server `--pr1me-glass-alpha`, clamped 0.04 to 0.10 (default 0.045) |
| line | white 8 % | Hairlines instead of shadows |
| text 1 / 2 / 3 | white 95 % / 68 % / 46 % | The only three text tiers |
| accent | `#7C5CFF` (logo violet) | Server `--pr1me-accent` overrides it |
| accent text | accent, lightened until 3:1 on the canvas | For accent-coloured text and icons |
| accent light | `#C9BDFF` | Overlines, Seerr marks |
| direct play | `#5EE6D8` | Only for "Direct play" |
| warning / danger | `#F5B544` / `#F2555A` | Warnings; destructive actions and errors |

Rules: the accent is state (progress, selection, toggles, seek bar, the active tab), never a heading
or a whole button. Primary actions (Play, Resume) are white with dark text. Favourite is a filled
white heart.

## Type

Bundled variable fonts in `assets/fonts` (SIL Open Font License): **Archivo** (width and weight axes)
for titles, **Inter** for everything else. Times and runtimes use tabular figures.

| Style | Font | Size / weight / width |
|---|---|---|
| display | Archivo | 44 / 780 / 80 % |
| title L | Archivo | 32 / 720 / 85 % |
| title M | Archivo | 22 / 700 / 88 % |
| section | Archivo | 19 / 650 / 90 % |
| body | Inter | 15 / 400, line height 1.5 |
| label | Inter | 13 / 600 |
| caption | Inter | 12 / 400, text 3 |
| overline | Inter | 11 / 600, +6 % tracking, upper case, accent light |
| timecode | Inter | 13 / 500, tabular figures |

Phones (shortest side < 600) scale text by 0.92 once (`main.dart`); the user's Text size setting
multiplies on top. Layout is not scaled a second time. No text below 11 px.

## Spacing and size

4-point grid: 4, 8, 12, 16, 24, 32, 48, 64.

- Gutter: compact 16, medium 24, expanded 32, large 32 (48 at 1440 and wider).
- Poster to title 8, poster to poster 12, row to row 32.
- Touch targets at least 44 x 44 (48 on phones).
- Radius: **4** artwork, **10** controls (buttons, inputs, menus), **16** containers (sheets, dialogs,
  panels, settings groups). Pills only for chips.
- Poster width: compact 104, medium 128, expanded and large 144. Wide cards 1.75 x at 16:9.

## Posters and rows

- The artwork is the card: 4 radius, 1 px inner highlight, skeleton in surface 1 at the exact size.
- Hover and keyboard focus: 1.03 scale over 200 ms and a 2 px white outline 3 px outside.
- Watched: 18 px dark disc with a check, top right. A collection shows how many titles it holds in
  the same dark badge, right of the check. In progress: 3 px accent bar inset 6 px.
- Row header: section style on the left. Desktop row arrows sit at the row edges.
- Search: one sideways row per kind (Movies, Series, Collections, Episodes, Discover on Seerr), with the
  number of results beside the title.

## Collections

The title page's header (backdrop, poster, facts, genres, buttons) with every title below it in a
grid, always oldest release first; there is no sort menu. Play starts the title you are in the
middle of, else the first unwatched one. A collection found on Seerr has the same page, where each
title can be requested.

## Navigation

- **Compact and medium (< 800):** bottom bar with five tabs: Home, Search, Library, Requests, Settings.
  No drawer. Library lists Favourites and every server library. History, Leaderboard and the account
  are reached from Settings. Active tab: white filled icon and label, 2 px accent mark above.
- **Expanded (800 to 1279):** 72 px rail: Home, Search, Library, Requests, Leaderboard, History,
  Settings. Active: white icon, 3 px accent bar on the left edge.
- **Large (1280 and wider):** 232 px sidebar with the same destinations and labels, then a Libraries
  group listing each library.
- **Avatar:** a circle top right of Home shows the Jellyfin user image, or the first letter of the user
  name when there is none. Tapping it opens Settings. In Settings, the avatar and Account >
  Profile picture let you choose a new picture (JPEG, PNG, WebP or GIF, up to 10 MB) or remove it;
  it is saved on the Jellyfin server (`POST /UserImage`, with `/Users/{id}/Images/Primary` as the
  fallback for older servers).
- **Watch Team:** a people icon left of the avatar on Home, only when the server has the Watch Team
  plugin. An accent dot marks an invitation, a new message or a video to join. It opens a page on
  phones and a 440 dialog from 800 px. The join popup sits at the top on phones and bottom right on
  wide windows, never over a video. In the player the same icon opens the chat panel, which
  also holds the voice buttons (join, mute, leave) and the voice volume; there is no separate mic button. Someone talking
  gets an accent ring. The icon turns accent while this device is in voice. Admins find the
  settings under Settings > Admin > Watch Team (stored in the plugin, `lib/team/`).
- **Update popup:** a dialog on Home (Windows and Android), once each time the app is opened, only for the version the
  admin picked under Settings > Admin > Update popup (`lib/update.dart`). It downloads and opens the installer inside the app, with no link shown.
- Inner pages use a transparent top bar with a 44 px back button.

## Buttons, dialogs, sheets

- Primary: white fill, dark text, 10 radius, 48 high on phones and 44 on desktop.
- Secondary: 12 % white fill, no border. Icon: 40 circle with 12 % white. Text: text 2.
- Destructive: red text inside a confirmation.
- Dialogs: surface 2, 16 radius, max 440 wide. Bottom sheets: surface 2, 16 top corners, grab handle.
- Menus: surface 3, 10 radius. Snackbars: floating, surface 3.

## Motion

| Token | Duration | Curve | Use |
|---|---|---|---|
| micro | 120 ms | easeOut | toggles, pressed states, tab marker |
| standard | 200 ms | (0.2, 0.8, 0.2, 1) | poster focus, fades, menus |
| page | 320 ms in, 220 ms out | easeOutCubic / easeInCubic | route: fade plus 16 px rise (iPhone keeps its swipe-back transition) |
| carousel | 450 ms | ease | Exclusives coverflow (unchanged) |

Only transform and opacity animate. With reduced motion (`MediaQuery.disableAnimations`) routes only
fade, posters don't scale, and the Exclusives autoplay stops.

## Exclusives banner

The coverflow geometry is unchanged. The heading is a static warm gold (`#E0A420` to `#FFD75E`) in
upper case with thin gold hairlines either side, matching `jellyfin-tbd-exclusive-style`.
No continuous shimmer.

## Player

- Top and bottom scrims instead of bars; the middle of the picture stays clean.
- Title in Archivo (22, 18 on phones); bare 20 px icons in 40 circles, the active one on 14 % white.
- Seek bar: 4 px track (6 px while hovered or dragged), played in the accent, buffered 38 % white,
  14 px white thumb. Trickplay frame 4 radius, timecode in tabular figures.
- Panels: surface 1 at 97 %, 16 radius.
- Lost connection: a small card in the middle of the picture (surface 1 at 97 %) says so while the player
  waits for the server and goes on by itself. Only when that fails does it offer Try again.
- Phone gestures unchanged: brightness on the left, volume on the right. The HUD is a slim vertical
  bar on that edge.

## Responsive

| Class | Width | Navigation | Gutter | Poster |
|---|---|---|---|---|
| compact | < 600 | 5-tab bar | 16 | 104 |
| medium | 600 to 799 | 5-tab bar | 24 | 128 |
| expanded | 800 to 1279 | rail 72 | 32 | 144 |
| large | 1280 and wider | sidebar 232 | 32 (48 at 1440+) | 144 |

## PR1ME Jelly Theme sync

`theme_sync.dart` still reads `/pr1mejellytheme/theme.css`, caches the palette under the
`palette` preference and bumps `paletteVersion`. Its values map to the tokens with guards:

| Server variable | Feeds | Guard |
|---|---|---|
| `--pr1me-accent`, `--pr1me-on-accent` | accent | accent text lightened to 3:1 on the canvas |
| `--pr1me-bg-color` | canvas and surfaces | lightness capped at 12 % |
| `--pr1me-glass-alpha` | surface step | clamped 0.04 to 0.10, never blurred |
| `--pr1me-radius` | containers = radius (max 20), controls = radius x 0.6 (max 12) | artwork stays 4 |
| `--pr1me-bg-image` | page background behind the main tabs | glow strength capped at 0.12 |
