## PR1ME 0.15.2

### Home stays up to date
- **Home reloads when you tap Home** and when you come back to PR1ME from another app. Progress
  made in Jellyfin Web or another app now shows in Continue watching without opening a title first.

### iPhone (new, sideloaded)
- **PR1ME for iPhone and iPad** (iOS 15 or later), as an unsigned IPA:
  `PR1ME-v0.15.2-ios-unsigned.ipa`. Install it with Sideloadly, AltStore or SideStore using your
  own Apple ID. With a free Apple ID the app has to be refreshed every 7 days.
- Hardware decoding with VideoToolbox, including 4K HDR and Dolby Vision files the phone supports.
  AV1 plays in software on iPhones without an AV1 decoder (iPhone 14 and older).
- Swipe up or down on the left side of the player to change brightness.
- Plays smoothly again after the screen is locked and unlocked: the hardware decoder is restarted
  when you come back, instead of falling back to slow software decoding.
- Still direct play: the server sends the file as it is, nothing is transcoded.
