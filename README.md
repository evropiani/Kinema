# Kinema

<img src="docs/logo.png" alt="Kinema icon" width="112" align="right">

A native iPhone and iPad client for [Jellyfin](https://jellyfin.org): your
films and shows, browsed in a quiet, warm look and played in a player made
for watching. It has the look and feel of [Kultr](https://evropiani.com/Kultr/) (cream
and charcoal pages, one orange, liquid glass that floats over them) and the
features you'd expect from the best paid video players, for free.

<p>
  <img src="docs/screenshots/1-home.jpg" alt="Home" width="19%">
  <img src="docs/screenshots/2-movie.jpg" alt="A film's page" width="19%">
  <img src="docs/screenshots/3-downloads.jpg" alt="Downloads" width="19%">
  <img src="docs/screenshots/4-library.jpg" alt="Library" width="19%">
</p>
<img src="docs/screenshots/5-player.jpg" alt="The player" width="78%">

The films in the screenshots are public domain or Creative Commons
([credits](docs/screenshots/CREDITS.md)).

## Features

- **Home** with a big carousel of what's new, **Continue Watching**,
  **Next Up**, the newest in each library, favourites, collections and
  genres. Choose the sections and their order in Settings.
- **Title pages** with the backdrop across the top (pull to stretch), the
  title's logo, year, rating, length and badges for 4K, HDR, Dolby Vision,
  Atmos and 5.1, then Play or Resume, watched, favourite, download and
  trailer. Shows list their seasons and episodes; every page has cast &
  crew, extras, similar titles, details and the file's tracks. Pick another
  version when a title has several.
- **Libraries** as posters, swiped through left and right, with sorting
  (name, date added, release date, rating, length, last watched, random),
  filters (unwatched, watched, in progress, favourites, genres, years), an
  A–Z jump down the side and a quick filter field. Collections and
  Favorites have pages of their own.
- **Search** across films, shows, episodes, people and collections as you
  type, with recent searches and genres to browse.
- **A player made for watching.** Tap to show the controls, double-tap
  either side to skip (keep tapping to skip further), hold anywhere for 2×
  (swipe up to keep it), swipe up and down on the left for brightness and on
  the right for volume, swipe sideways to seek with thumbnails from the
  server's trickplay images, pinch to fill the screen. Speeds from 0.25× to
  4×, chapters, **Skip Intro**, **Skip Credits** and **Up Next** with a
  countdown, previous and next episode, an episode list, screen lock,
  fit / fill / stretch, Picture in Picture, AirPlay, lock-screen controls,
  playback info (method, codecs, bitrates, dropped frames), screenshots
  (JPEG, PNG or HEIC) and **GIF recording**. The next episode is preloaded
  near the end. Where the server knows no intro or credits, Kinema finds
  them in the online databases [TheIntroDB](https://theintrodb.org) and
  [IntroDB](https://introdb.app), or you mark them once for the whole show.
- **Subtitles drawn by Kinema**, in your style: size, colour, outline,
  background, brightness, font and position, a **second subtitle track** at
  the same time, a delay to fix out-of-sync files, and a **search for
  subtitles online** through your server's providers. SRT, ASS/SSA and
  WebVTT are read directly; picture subtitles (PGS, VobSub) are drawn into
  the video by the server.
- **Plays everything your server has.** MP4 and MOV files play as they are;
  MKV, AVI, WebM, DTS, TrueHD and the rest are repackaged into HLS by the
  server on the fly (copying the streams, so nothing is lost) or converted
  when needed. HEVC, HDR10, HLG and Dolby Vision play where the iPhone can.
  Watching is reported to the server, so progress follows you everywhere.
- **Downloads** for watching offline, as the original file or a smaller
  copy made by the server, with their subtitles (also ones found online
  later) and artwork, several at a time, paused and resumed one by one or
  all together, with a floating progress strip. Shows are folders with their
  seasons inside, and everything shows whether it's watched or how much is
  left. Sort by newest, name or size, show only what's unwatched, select
  several films, shows, seasons or episodes to delete or mark as watched, or
  clear everything watched in one go. A show's unwatched episodes download
  in one go, Kinema can keep the next episodes of the shows you're watching
  downloaded by itself, and an icon by each title says whether it's
  downloaded, whole or in part. What you watch or start offline is sent to
  the server as soon as it can be reached.
- **Watch together** with Jellyfin's SyncPlay: start a watch party from
  Home, a title's menu or the player, and everyone in it (in Kinema, the
  Jellyfin web app or Jellyfin's Android apps) plays, pauses, seeks and
  moves to the next episode at the same moment. Kinema stays in step by
  playing a touch faster or slower for a moment, and waits for whoever is
  still buffering.
- **Requests** through [Jellyseerr or Seerr](https://github.com/seerr-team/seerr),
  signed in with your Jellyfin account: what your server doesn't have shows
  up under your search results, films are requested with one tap and shows
  season by season, and Settings → Requests shows where each request stands.
- **Settings for everything**, modelled on VidHub's: hide spoilers, default
  sorting, a prompt before streaming on mobile data, the maximum cache,
  decoding switches, when the controls hide, landscape by default, seek
  sensitivity, subtitle rules, GIF frame rate and size, concurrent
  downloads, and for admins library scans and metadata refreshes.
- **Several servers and users**, sign-in one step at a time with a password or
  a **Quick Connect** code, a list of the server's users to tap, and Jellyfin's demo server
  to try without one. Kinema can also sign other devices in with Quick
  Connect, from Settings → Accounts.
- **Kultr's look.** Cream pages and warm black text in light mode, warm
  charcoal in dark, and one orange for whatever you can tap. No gradients:
  the posters are the colour. Text follows Larger Text in the iPhone's
  settings, and light and dark follow the iPhone (or choose one), with
  **Night mode** for OLED screens. Four app icons in Kultr's colours, Cream,
  Ember, Night and Classic, in Settings → Appearance.
- **Liquid glass** on iOS 26 (the system's own tab bar with the round
  search button); on iOS 17 and 18 Kinema draws a floating glass bar that
  behaves the same way.
- **Updates from inside the app**: Kinema tells you about new versions,
  shows what's new, and hands the update to SideStore or AltStore. After
  updating, a What's new page shows once what changed since the version you
  had.

## Getting it

Kinema isn't on the App Store. You install it yourself, a process called
*sideloading*, which works on any iPhone or iPad running iOS 17 or later
without jailbreaking. There are two ways, a cheap one and a free one.

**➡️ Step-by-step guide for first-timers: [docs/INSTALL.md](docs/INSTALL.md)**

### Cheap: FlareStore

**[FlareStore](https://flarestore.vip/r/evropiani) is by far the easiest
method.** It costs a few dollars for a whole year, needs no computer, and
there is nothing to refresh every week. Get a plan (the cheapest is enough),
install the FlareStore app, add the source
`https://evropiani.com/apps.json` and install Kinema from it.
[Step by step](docs/INSTALL.md#cheap-flarestore)

<sub>Referral link: the price is the same for you, and evropiani gets a share.</sub>

### Free: your own Apple ID

You need a free Apple ID and a computer (Windows, macOS or Linux), or
SideStore on the iPhone. Download `Kinema.ipa` from the
[latest release](https://github.com/evropiani/Kinema/releases/latest),
then install it with your Apple ID using
[Sideloadly](https://sideloadly.io) (Windows, macOS),
[AltStore](https://altstore.io) (Windows, macOS),
[Impactor](https://github.com/khcrysalis/PlumeImpactor) (Linux) or
[SideStore](https://sidestore.io) (on the iPhone).

With a free Apple ID the app has to be re-signed every 7 days. SideStore and
Sideloadly can do that for you automatically. Your servers, downloads and
settings survive it.

### Updates

**Source for FlareStore, AltStore and SideStore:**
`https://evropiani.com/apps.json`
Add it once and new versions arrive as updates. Installing a new release over
the old one keeps your servers, downloads and settings.

The IPA is unsigned: the tool you install it with signs it for your device.
Every push to `main` is built by GitHub Actions, and the resulting IPA
replaces the one on the current release.

## Building

Requirements: macOS with Xcode 26 or newer (the iOS 26 SDK; the app itself
runs on iOS 17 and later). Then:

```sh
swift test --package-path KinemaCore    # core unit tests, no simulator needed (also runs on Linux)
open Kinema.xcodeproj                   # choose your team under Signing & Capabilities, then Run
```

The core tests can also run against a real server:

```sh
KINEMA_LIVE_SERVER=https://demo.jellyfin.org/stable KINEMA_LIVE_USER=demo swift test --package-path KinemaCore
```

To build the same unsigned IPA the workflow publishes:

```sh
xcodebuild build -project Kinema.xcodeproj -scheme Kinema -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO
mkdir -p Payload && cp -R build/Build/Products/Release-iphoneos/Kinema.app Payload/
zip -qry Kinema.ipa Payload
```

### Releasing

Bump `MARKETING_VERSION` in `Kinema.xcodeproj/project.pbxproj`, add notes as
`.github/release-notes/v<version>.md`, and push to `main`. The **iOS**
workflow runs the core tests, builds the IPA and publishes it as the GitHub
release `v<version>`, creating the release if it doesn't exist yet or
replacing its IPA if it does. The build number is the workflow's run number.

On other branches the workflow builds for the simulator instead, signs in to
Jellyfin's demo server and takes screenshots of the main screens, which it
pushes to the `ci-screenshots` branch.

It then updates the AltStore / SideStore source kept in a gist, with
Kultr_iOS's `.github/scripts/build-source.py`, when the repository has a
`GIST_TOKEN` secret (a token with only the *gist* scope).

## How it is put together

| Part | What it holds |
| --- | --- |
| `KinemaCore` | Plain Swift, no UIKit or AVFoundation: the Jellyfin API client and its models, the device profile that tells the server what the iPhone plays, the stream resolver (direct play, remux or transcode; track choice by language and subtitle mode), the SRT / WebVTT / ASS subtitle parsers, BlurHash, formatting, versions and release notes, the download records and the settings model. A Swift package, unit-tested with `swift test`. The app compiles the same sources directly. |
| `Kinema` | The iOS app: accounts in the Keychain, the player (AVPlayer with Kinema's own subtitle renderer, gestures, segments, Up Next, Picture in Picture, Now Playing and progress reporting), background downloads (files and HLS movie packages), and the SwiftUI interface. |

No third-party dependencies: SwiftUI, AVFoundation, AVKit, MediaPlayer,
VideoToolbox and Network from the iOS SDK.

## License

GNU General Public License v3.0, see [LICENSE](LICENSE). You may use, change
and share Kinema, and whoever passes a changed version on has to share its code
under the same license. Up to version 1.9.0, Kinema was under the Apache
License 2.0.

The license covers the code, not the names “evropiani” and “Kinema” or their
logos and icons. If you publish a version of your own, give it another name and
icon.
