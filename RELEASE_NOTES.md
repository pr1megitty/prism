## PR1ME 0.15.1

### Smoother 4K on low-end Windows laptops
- **Draws the picture at your screen's size, not the video's.** A 4K film used to be rendered at
  full 4K every frame and then shrunk by the screen, which weak laptop graphics (Celeron, Pentium,
  UHD 600) could not keep up with. PR1ME now renders at most at the monitor's size. On a 1080p or
  smaller screen that is a quarter of the work or less, with the same picture.
- **Lighter picture settings when frames drop.** If the video still stutters, PR1ME switches by
  itself to simpler scaling and turns off per-frame HDR brightness measuring, and says so on screen.
  It stays that way until the app is closed. Faster PCs never switch and keep full quality.
- Still direct play: the server sends the file as it is, nothing is transcoded.
