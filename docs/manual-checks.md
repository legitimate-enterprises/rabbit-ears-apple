# Manual checks
Checks that need a person, judged on the images `make screenshots` writes,
plus anything a device must show.

------------------------------------------------------------------------
## Every device
- No half-loaded art and no debug overlay in any image; every image of
  `screenshots/`.
- Avatars: each person is drawn by the shared avatar view, a Gravatar where
  the person has one, never a monogram left in its place, and the same place
  shows an avatar or plain text alike on every client;
  `screenshots/*/05-whos-watching.png` and
  `screenshots/*/07-watch-together.png`.
- While a Gravatar loads, the monogram shows, and the Gravatar fades in
  quickly once loaded; open Who's watching on a device with a cold cache.
- Home's Continue Watching features Sprite Fright, with the Christmas row
  (Merry Movies) in view where the layout has room;
  `screenshots/*/01-home.png`.
- Every movie station shows its art; `screenshots/*/06-stations.png`.
- The player is paused near 2:48 with its controls showing;
  `screenshots/*/03-player.png`.

------------------------------------------------------------------------
## iPhone and iPad
- Now Playing: Shuffle, Repeat and Stop are icons without text; the title is
  not cut short while there is room; the clocks and transport controls are
  whole and on screen; `screenshots/iphone/04-now-playing.png` and
  `screenshots/ipad/04-now-playing.png`.
- On an iPad, Preferences > Downloads says "On this iPad"; open it on an
  iPad.

------------------------------------------------------------------------
## Apple TV
- Now Playing: Shuffle, Repeat and Stop are icons without text, and the hint
  "Click left or right to change track" wraps rather than being cut short;
  `screenshots/tv/04-now-playing.png`.

------------------------------------------------------------------------
## Mac
- Now Playing: the title is not cut short while there is room, and the
  clocks and transport controls are whole;
  `screenshots/macos/04-now-playing.png`.

------------------------------------------------------------------------
## CarPlay
- `make screenshots-carplay` needs an iPhone connected to this Mac with the
  checkout's build signed in to the demo as Maya, and Apple's CarPlay
  Simulator; the CarPlay screen of the iOS simulator does not run the app.
- The Road Trip playlist lists its tracks with art, and Now Playing shows
  Monkeys Spinning Monkeys from it; `screenshots/carplay/01-playlist.png` and
  `screenshots/carplay/02-now-playing.png`.


------------------------------------------------------------------------
*End of Manual checks*
