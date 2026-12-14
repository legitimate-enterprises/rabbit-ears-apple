# Rabbit Ears for Apple
The macOS, iOS and Apple TV apps for [Rabbit Ears](https://github.com/legitimate-enterprises/rabbit-ears),
a self-hosted open-source media server. They are for anyone who runs a
Rabbit Ears server or is invited to one.

------------------------------------------------------------------------
## How It Works
- Three Swift apps over one shared kit. Each app compiles the kit into its
  own framework, linked with the API package, and adds its platform's views.
- The apps talk only to a Rabbit Ears server, through that server's REST
  API. `openapi.yaml` is the server's spec at the release the apps are built
  against. `make spec VERSION=<server version>` replaces it with another
  release's and regenerates the API package; `make lint` fails when the two
  disagree.
- The apps render from a local SQLite replica kept current by the server's
  sync API. A change the server can replay applies there at once and queues
  until the server takes it, so it works offline.
- The Xcode projects are generated from each app's `project.yaml` by
  `make deps` and are not committed.
- The kit reads SQLite through GRDB, built by `make deps` under `build/grdb`
  against the server's own SQLite release, never the system's. Both are
  pinned in `apple/scripts/grdb-source.sh`.
- Tests that need a server build one from its repository at the tag for
  `openapi.yaml`'s version, cloned under `build/`. Set
  `RABBIT_EARS_SERVER_SRC` to a checkout of that repository to use it
  instead.
- Every green CI run on `main` signs all three apps and uploads them to
  App Store Connect, where they land in TestFlight, as version `M.m.N` and
  build `N`: `M.m` from `apple/version.yaml`, and `N` the commit's ordinal
  on `main`. `make deploy` tags `main` `v<M.m.N>` once CI is green there;
  the tag submits nothing.

Limitations: an upload has no rollback, and promotion from TestFlight to
the App Store is done by hand in App Store Connect.

------------------------------------------------------------------------
## Requirements
- macOS with Homebrew, Xcode 27 and `make`.
- iOS and Apple TV tests: an iPhone and a tvOS simulator runtime.
- Tests that run a server: Go and `ffmpeg`, which those targets install,
  and Python 3, `jq` and `git`.
- `make deps` installs the rest.

------------------------------------------------------------------------
## Repository
- `apple/` Common Swift kit, its tests, the API package and release scripts.
- `macos/` macOS app.
- `ios/` iOS app.
- `tvos/` Apple TV app.
- `scripts/` release, CI and demo server tooling.
- `screenshots/` App Store screenshots, which `make screenshots` writes.
- [docs/manual-checks.md](docs/manual-checks.md) what a person checks on
  them and on a device.

------------------------------------------------------------------------
## Simulator UI tests
`make -C ios test-ui` and `make -C tvos test-ui` exercise sign-in, profile
selection, movie browsing and advancing video playback. Both run in CI and
through root `make test`. Beyond the requirements of tests that run a server,
they need iOS and tvOS 27+ simulator runtimes, a logged-in macOS desktop
session and `ffprobe`. Missing prerequisites or skipped tests fail the run.

`make -C macos test-ui` runs the same flow in the Mac app on this Mac's own
desktop, so it runs in CI, on a hosted runner, but not through root `make
test`. Without a logged-in desktop session it fails.

Each run creates its own simulator and local server with fictional media.
Logs and XCTest result bundles stay under that client's `build/ui-tests/`.

------------------------------------------------------------------------
## Store screenshots
`make screenshots` signs the iPhone, iPad and Apple TV apps in to the demo
server named in `.envrc.local` (see `.envrc.local.sample`) and writes each
device's App Store set to `screenshots/<device>/`, replacing the committed
images. Each device has its own target too (`make screenshots-iphone`);
`ONLY=01,05` takes just those shots.
- Each simulator is the run's own, named "Rabbit Ears Screenshots
  <device>", and stays signed in between runs.
- The run fails on an error, alert, spinner or keyboard on screen, a missing
  profile, station or Watch Together guest, or an image of the wrong size.
- It leaves the demo as it found it: the movie's resume position at 2:48, no
  Watch Together of its own open, and no new devices: its API sign-ins are
  kept in `build/screenshots/` and reused.
- `make screenshots-macos` drives this Mac's desktop, which must be
  unlocked: it runs the checkout's Mac app in a 1440×900 window on a Retina
  display. It signs the app out of any other server and keeps its demo sign-in
  for later runs.
- `make screenshots-carplay` needs a connected iPhone and Apple's CarPlay
  Simulator; without them it says so and stops.

------------------------------------------------------------------------
*End of README*
