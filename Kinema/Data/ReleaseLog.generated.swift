// Made by .github/scripts/release-log.py from .github/release-notes; don't edit by hand.

/** Every released version's notes (Markdown), newest first. */
let RELEASE_LOG: [(version: String, notes: String)] = [
    ("1.8.2", ####"""
A tap on the video in iOS's own player opens Kinema.

## New

- **Open on the player.** A video that started floating when you left goes back into the player when you return to Kinema, from the Lock Screen, the Dynamic Island or the Home Screen. Picture in Picture you started with its button keeps floating. To let every video float on, turn off Settings → Playback → Open on the player.

## Fixed

- **Tapping what's playing on the Lock Screen, in the Dynamic Island or in Control Center did nothing.** Some stores install Kinema under another ID than the one they sign it with, and iOS looked for an app that didn't exist. Kinema now tells iOS where to find it.
- **A floating video could end by itself.** When Picture in Picture started, the closing player sometimes took the video with it.

## Install

Download **Kinema.ipa** below and install it with **Sideloadly** (Windows, Mac), **AltStore** (Windows, Mac) or **Impactor** (Linux) — or with no computer at all, through **SideStore** installed by **SideInstaller** (only from sideinstaller.net) with **LocalDevVPN** connected. New to this? Follow the step-by-step guide: https://github.com/evropiani/Kinema/blob/main/docs/INSTALL.md

Installing over an earlier version keeps your servers, downloads and settings. Kinema needs iOS 17 or later and a Jellyfin server (10.9 or later).
"""####),
    ("1.8.1", ####"""
Many fixes after a check of the whole app, above all for downloads and for your place in a film.

## Fixed

- **Your place in a film is safe.** Closing a video before it had loaded, or after "Can't play this", could set its resume point on the server back to the start.
- **Downloads are complete or not there.** A download that iOS stopped halfway, for example when Kinema was closed in the app switcher, could show as finished. Kinema now checks that all of it is there and goes on with it if not. A finished download can no longer be deleted by a second one of the same film.
- **Each account has its own downloads**, also with two accounts on the same server. Before, one could replace or delete the other's copy.
- **Your list of downloads has a copy to fall back on** if its file can't be read.
- **Screenshots and GIFs work for every video**, not only the first one after opening Kinema.
- **The X on Up Next counts.** The next episode no longer starts after you closed it.
- **Picture in Picture stays small** when the next episode starts.
- Subtitles that arrive late no longer replace the right ones.
- Home keeps what it showed when the connection drops, and Library, Search, a show's page and the lists say when the server can't be reached, with a button to try again. New libraries show up without a restart.
- **Hide spoilers** now also covers the pictures on Home, on an episode's page, in Downloads, in Up Next and in the player's list of episodes.
- "Keep the next episodes" no longer brings back an episode you deleted by hand.

## Safer

- **Signing out signs out of everything.** The account's sign-in ends on the server, its running downloads stop, and its Seerr sign-in is removed from the phone. That works for accounts you aren't using at the moment, too.
- **Kinema asks before it sends a password without encryption.** That's when a server outside your home network, or a Seerr, can only be reached over plain http. At home, nothing changes.
- When you switch accounts, a video still playing is closed first, so its progress stays with the account that watched it.
- Subtitles, the preview pictures on the time bar and downloads of the original file no longer carry the server's sign-in in their address. For streaming and for converted downloads it has to stay there, because iOS's video player offers no other way.
- Settings → About names everything Kinema talks to.

## Install

Download **Kinema.ipa** below and install it with **Sideloadly** (Windows, Mac), **AltStore** (Windows, Mac) or **Impactor** (Linux) — or with no computer at all, through **SideStore** installed by **SideInstaller** (only from sideinstaller.net) with **LocalDevVPN** connected. New to this? Follow the step-by-step guide: https://github.com/evropiani/Kinema/blob/main/docs/INSTALL.md

Installing over an earlier version keeps your servers, downloads and settings. Kinema needs iOS 17 or later and a Jellyfin server (10.9 or later).
"""####),
    ("1.8.0", ####"""
A better Downloads tab: see what you've watched, seasons in folders, and delete many at once.

## New

- **Watched at a glance.** Downloads you've watched have a tick, and the ones you started say how much is left. A show and a season count what you haven't watched yet. Mark something as watched or unwatched by swiping it to the right or holding it, with or without a connection.
- **Seasons in folders.** A show in Downloads opens to its seasons, and a season to its episodes.
- **Select.** Tap **Select** and pick films, whole shows, seasons or single episodes, then delete them together or mark them as watched. **Select All** picks everything shown.
- **Delete Watched** clears every download you've watched, at the bottom of the Downloads tab, under **Filter**, or in the **•••** menu of a show or season. Kinema asks first and says how much space it frees.
- **Sort and filter.** Order your downloads by newest, name or size, and show everything, only what's unwatched, or only what's watched.

## Better

- **Watching is synced at the next chance.** What you watched or started offline goes to your server as soon as it can be reached: when the connection is back, when you open Kinema, and every now and then in between. That also works when you've deleted the download by then, and when the connection drops while you're streaming.
- **It works in the other direction, too.** What you watched on another device shows up in Downloads when you open them, or when you pull the page down. If you've watched on since on another device, that isn't overwritten.
- Your place in a download is saved while it plays, so it isn't lost if iOS closes Kinema.
- Opening something you've already watched just for a moment no longer marks it as unwatched.

## Good to know

- iOS doesn't let Kinema sync while it's closed, so open it once after watching offline.
- If **Keep the next episodes** is on in Settings → Downloads, episodes Kinema downloaded by itself are still deleted once you've watched them. Turn off **Delete them once watched** there to keep them.

## Install

Download **Kinema.ipa** below and install it with **Sideloadly** (Windows, Mac), **AltStore** (Windows, Mac) or **Impactor** (Linux) — or with no computer at all, through **SideStore** installed by **SideInstaller** (only from sideinstaller.net) with **LocalDevVPN** connected. New to this? Follow the step-by-step guide: https://github.com/evropiani/Kinema/blob/main/docs/INSTALL.md

Installing over an earlier version keeps your servers, downloads and settings. Kinema needs iOS 17 or later and a Jellyfin server (10.9 or later).
"""####),
    ("1.7.1", ####"""
Kinema's new home is evropiani.com.

## Changed

- **Announcements come from evropiani.com.** The short notes Kinema shows now and then are read from the new site first, and from kultr.cc when it can't be reached.
- **Website** is new in Settings → About, and opens [evropiani.com/Kinema](https://evropiani.com/Kinema/).

## Good to know

- Getting updates through SideStore, AltStore or FlareStore? The source is now `https://evropiani.com/apps.json`. The old link keeps working.

## Install

Download **Kinema.ipa** below and install it with **Sideloadly** (Windows, Mac), **AltStore** (Windows, Mac) or **Impactor** (Linux) — or with no computer at all, through **SideStore** installed by **SideInstaller** (only from sideinstaller.net) with **LocalDevVPN** connected. New to this? Follow the step-by-step guide: https://github.com/evropiani/Kinema/blob/main/docs/INSTALL.md

Installing over an earlier version keeps your servers, downloads and settings. Kinema needs iOS 17 or later and a Jellyfin server (10.9 or later).
"""####),
    ("1.7.0", ####"""
Watch together, and request what your server doesn't have.

## New

- **Watch together (SyncPlay).** Start a watch party with the round button beside your account on Home, from a title's **•••** menu, or from the player (the two-people button at the top). Others on your Jellyfin server join it from Kinema, the Jellyfin web app or Jellyfin's Android apps. Play, pause, skipping, chapters and the next episode happen for everyone at the same moment; when someone's connection stalls, the others wait for them. Kinema keeps in step by playing a touch faster or slower for a moment, or jumping when it's far off.
  - In a party, speed stays at 1× and automatic intro and credit skipping shows the Skip button instead, so it's everyone's call. Closing the player leaves the party; **Stop for everyone** ends what's playing.
  - A strip over the tab bar shows the party you're in. Tap it for who's watching.
  - Everyone needs their own account on your server, with SyncPlay allowed (it is by default).
- **Requests.** Connect Kinema to **Jellyseerr** or **Seerr** in Settings → **Requests**, signed in with your Jellyfin account. Then search: what isn't on your server shows up under the results as **Not on Your Server**. Tap a film to request it, or a show to pick its seasons. A show's **•••** menu can request its missing seasons. Settings → Requests lists what you asked for and where each request stands, and you can withdraw one that's still waiting.
- **What's new.** After each update, Kinema shows once what the new version brings (and what came in any versions you skipped). Settings → About → **What's new** opens it again.

## Install

Download **Kinema.ipa** below and install it with **Sideloadly** (Windows, Mac), **AltStore** (Windows, Mac) or **Impactor** (Linux) — or with no computer at all, through **SideStore** installed by **SideInstaller** (only from sideinstaller.net) with **LocalDevVPN** connected. New to this? Follow the step-by-step guide: https://github.com/evropiani/Kinema/blob/main/docs/INSTALL.md

Installing over an earlier version keeps your servers, downloads and settings. Kinema needs iOS 17 or later and a Jellyfin server (10.9 or later).
"""####),
    ("1.6.0", ####"""
News about the K apps, shown right in Kinema.

## New

- **Announcements.** Now and then Kinema shows a short note when you open it, for example about a new K app to try or an update worth getting. Tap **Close** (or the note's button) and that note is gone for good; the next new one shows up without updating Kinema. Kinema looks for them at kultr.cc when it opens and when you come back to it. Offline, nothing shows.

## Install

Download **Kinema.ipa** below and install it with **Sideloadly** (Windows, Mac), **AltStore** (Windows, Mac) or **Impactor** (Linux) — or with no computer at all, through **SideStore** installed by **SideInstaller** (only from sideinstaller.net) with **LocalDevVPN** connected. New to this? Follow the step-by-step guide: https://github.com/evropiani/Kinema/blob/main/docs/INSTALL.md

Installing over an earlier version keeps your servers, downloads and settings. Kinema needs iOS 17 or later and a Jellyfin server (10.9 or later).
"""####),
    ("1.5.0", ####"""
## Kinema 1.5

- **Kultr's look.** Kinema now looks like Kultr: cream pages and warm black text in light mode, warm charcoal in dark (pure black with Night mode), and one orange for whatever you can tap. No gradients: the posters and backdrops are the colour.
  - Buttons on the page are flat, like Apple Music's: **Play** is orange, the round buttons under it and the chips (sorting, filters, seasons) are sand with an orange label. Liquid glass is kept for what floats over the page: the tab bar, the search button, the Downloads title's Pause All.
  - Text follows **Larger Text** in the iPhone's settings.
  - Light and dark now follow the iPhone by default (as in Kultr); if you picked one before, that stays.
- **Four app icons in Kultr's colours.** The Kinema logo now comes in **Cream** (the new main icon), **Ember**, **Night** and **Classic** (the blue of Kinema 1.0). Choose one in Settings → Appearance → App icon.

## Install

Download **Kinema.ipa** below and install it with **Sideloadly** (Windows, Mac), **AltStore** (Windows, Mac) or **Impactor** (Linux) — or with no computer at all, through **SideStore** installed by **SideInstaller** (only from sideinstaller.net) with **LocalDevVPN** connected. New to this? Follow the step-by-step guide: https://github.com/evropiani/Kinema/blob/main/docs/INSTALL.md

Installing over an earlier version keeps your servers, downloads and settings. Kinema needs iOS 17 or later and a Jellyfin server (10.9 or later).
"""####),
    ("1.4.1", ####"""
## Kinema 1.4.1

- **Audio languages in downloads.**
  - When iOS can't play a file as it is (MKV and the like), the server repackages it for the download, even at Original quality, and its copy can hold only one audio language. Until now that was always the file's default (often Japanese for anime), and choosing another language in the player did nothing.
  - **Choose the language when downloading:** the download sheet now has an **Audio** choice when the files have several languages, and remembers it. Set the default in Settings → Downloads → **Audio language**; keeping the next episodes downloaded uses it too.
  - **Other languages still play:** picking a language that isn't in the download plays it from your server, from where you are, when there's a connection (and says so when there isn't). The Audio panel marks the languages that aren't in the download.
  - The Downloads list shows **Original, repackaged · Japanese** for such copies, and holding one offers **Download in Another Language**.
  - Original files that keep all their languages (MP4) now switch more reliably, also when the file doesn't group its audio tracks the way iOS expects.
- **Tracks stay right after finding a subtitle.** Jellyfin numbers all of a video's tracks again when a subtitle is added (it lists subtitle files first). Kinema now follows the tracks across that, so the chosen audio and subtitles and a download's saved subtitles don't get mixed up.
- **Pause All / Resume All** sits next to the Downloads title as a glass button.

## Install

Download **Kinema.ipa** below and install it with **Sideloadly** (Windows, Mac), **AltStore** (Windows, Mac) or **Impactor** (Linux) — or with no computer at all, through **SideStore** installed by **SideInstaller** (only from sideinstaller.net) with **LocalDevVPN** connected. New to this? Follow the step-by-step guide: https://github.com/evropiani/Kinema/blob/main/docs/INSTALL.md

Installing over an earlier version keeps your servers, downloads and settings. Kinema needs iOS 17 or later and a Jellyfin server (10.9 or later).
"""####),
    ("1.4.0", ####"""
## Kinema 1.4

- **Pause downloads.** The Downloads tab has **Pause All** / **Resume All** above what's downloading, and a pause / play button on each download (also when you hold it). Paused downloads keep what they've got and stay paused after Kinema closes.
- **Mobile data is respected.** With Settings → Downloads → Download on mobile data off, downloads now wait for Wi-Fi: when Kinema starts, when you leave Wi-Fi in the middle of a download, and also while Kinema is closed in the background. Turning it on lets waiting downloads carry on.
- **Subtitles you find online reach your downloads.** A subtitle found with Find Subtitles in the player is saved with the download of that episode or film, and subtitles added on the server later are saved the next time you play the download with a connection. Find Subtitles now also works while playing a download, and holding a download offers **Get New Subtitles**. Switch it with Settings → Downloads → **Add subtitles found later**.
- **Player buttons stay centred.** Play sits in the middle even when there's no previous or next episode (on the first or last episode).
- **Portrait works properly.** In portrait the middle buttons move closer together and the tools along the bottom become icons, so nothing is squashed or cut off. Choosing Portrait or Landscape in ••• now sticks, also for the next episodes, instead of flipping back after a moment or at the next episode.

## Install

Download **Kinema.ipa** below and install it with **Sideloadly** (Windows, Mac), **AltStore** (Windows, Mac) or **Impactor** (Linux) — or with no computer at all, through **SideStore** installed by **SideInstaller** (only from sideinstaller.net) with **LocalDevVPN** connected. New to this? Follow the step-by-step guide: https://github.com/evropiani/Kinema/blob/main/docs/INSTALL.md

Installing over an earlier version keeps your servers, downloads and settings. Kinema needs iOS 17 or later and a Jellyfin server (10.9 or later).
"""####),
    ("1.3.0", ####"""
## Kinema 1.3

- **See what's downloaded at a glance.** A download icon now sits next to the title on Home (the carousel, Continue Watching, Next Up and every row), in the Library and in search:
  - **Filled** when a film or episode is downloaded, and for a show or a season when **every episode you haven't watched yet** is downloaded.
  - **Dotted** when only some of a show's or season's episodes are, for example when you've watched 5 of 10 and downloaded 6 to 8.
- **Download asks what to download.** On a show's or season's page, tapping **Download** offers **Unwatched episodes** or **All episodes**. The button then says **Downloaded** or **Partly**, and season tabs show the same icon. The season menu and holding a poster offer both too.
- **Keep the next episodes downloaded.** Settings → Downloads → **Keep the next episodes** (1, 2, 3, 5 or 10): for every show you've downloaded an episode of, Kinema keeps that many of the next episodes after the last one you watched downloaded, and fetches more as you watch, when it comes back to the front and after the player closes. **Delete them once watched** (on by default) clears the ones it downloaded this way after you've seen them; episodes you downloaded yourself are never deleted.

## Install

Download **Kinema.ipa** below and install it with **Sideloadly** (Windows, Mac), **AltStore** (Windows, Mac) or **Impactor** (Linux) — or with no computer at all, through **SideStore** installed by **SideInstaller** (only from sideinstaller.net) with **LocalDevVPN** connected. New to this? Follow the step-by-step guide: https://github.com/evropiani/Kinema/blob/main/docs/INSTALL.md

Installing over an earlier version keeps your servers, downloads and settings. Kinema needs iOS 17 or later and a Jellyfin server (10.9 or later).
"""####),
    ("1.2.0", ####"""
## Kinema 1.2

- **Intros and credits found for you.** Where your server doesn't know an episode's or film's intro and credits, Kinema now looks them up in **TheIntroDB** and **IntroDB**, free online databases of intro, recap and credit times kept by their users (by the title's TMDB, TVDB or IMDb id). The Skip Intro and Skip Credits buttons, automatic skipping and Up Next at the credits then work everywhere, also for downloads watched offline.
- **Switch it on and off where you are**: Settings → Playback → Skipping has **Find intros and credits online** next to the choices for intros, credits and recaps, and the player's ••• menu now has **Skip intros automatically**, **Skip credits automatically** and **Find intros and credits online**, and says where the times came from.
- What your server knows comes first, then the marks you set yourself, then the databases.
- **Quick Connect from Kinema.** Settings → Accounts has a **Quick Connect** button on the account you're using: type the code a TV, computer or another phone shows on its Quick Connect screen, and it's signed in as you.

## Install

Download **Kinema.ipa** below and install it with **Sideloadly** (Windows, Mac), **AltStore** (Windows, Mac) or **Impactor** (Linux) — or with no computer at all, through **SideStore** installed by **SideInstaller** (only from sideinstaller.net) with **LocalDevVPN** connected. New to this? Follow the step-by-step guide: https://github.com/evropiani/Kinema/blob/main/docs/INSTALL.md

Installing over an earlier version keeps your servers, downloads and settings. Kinema needs iOS 17 or later and a Jellyfin server (10.9 or later).
"""####),
    ("1.1.0", ####"""
## Kinema 1.1

- **Swipe between libraries.** The Library tab now pages left and right through your libraries, Collections and Favorites; the tabs on top follow along and still work with a tap.
- **Every VidHub setting, where it makes sense for Jellyfin.** Settings has new **General**, **Player** and **Screenshots & GIFs** pages:
  - **General**: hide spoilers (unwatched episodes' descriptions and stills), the default sort and order for libraries, ask before streaming on mobile data, which libraries show, your library's film, show and episode counts, and, for server admins, **Scan All Libraries**.
  - **Playback**: **preload the next episode** so it starts at once, a **maximum cache** slider for how much video loads ahead, remember the last playback speed, background playback, and HEVC, Dolby Vision and AV1 decoding switches.
  - **Player**: when the controls hide (or never), the shadow behind them, landscape by default, screenshot and GIF buttons, and swipe-to-seek sensitivity.
  - **Subtitles**: prefer subtitles inside the video or separate files, whether embedded subtitles come on by themselves, and the language online search starts with.
  - **Downloads**: how many download at once, pause them while a video plays, and a floating progress strip over the tab bar.
- **Record GIFs** from the player, and save screenshots as JPEG, PNG or HEIC.
- **Mark intros and credits yourself** (••• in the player) for shows your server has no markers for; Kinema then skips them and shows Up Next at the credits for every episode.
- **Refresh details and artwork** for a title from its page, for server admins.
- **Poster size** now applies everywhere: Home, the Library, search and actors' pages, with a preview in Settings.
- **Appearance** is simpler: the colour option is gone. Title pages take their colour from their artwork, and everything else uses Kinema's blue. "Artwork behind pages" is now called **Blurred artwork behind title pages**, which is what it does.

## Install

Download **Kinema.ipa** below and install it with **Sideloadly** (Windows, Mac), **AltStore** (Windows, Mac) or **Impactor** (Linux) — or with no computer at all, through **SideStore** installed by **SideInstaller** (only from sideinstaller.net) with **LocalDevVPN** connected. New to this? Follow the step-by-step guide: https://github.com/evropiani/Kinema/blob/main/docs/INSTALL.md

Installing over 1.0 keeps your servers, downloads and settings. Kinema needs iOS 17 or later and a Jellyfin server (10.9 or later; 10.10 or later for the server's own Skip Intro and Skip Credits).
"""####),
    ("1.0.0", ####"""
## The first Kinema

A native iPhone and iPad client for **Jellyfin**, with the look of **Kultr** and a player made for watching.

- **Home**: a carousel of what's new, **Continue Watching**, **Next Up**, the newest in each library, favourites, collections and genres, in the order you choose.
- **Title pages** tinted by their own artwork: the backdrop across the top, the title's logo, badges for 4K, HDR, Dolby Vision, Atmos and 5.1, Play or Resume, watched, favourite, download and trailer, seasons and episodes, cast & crew, extras, similar titles, versions and the file's tracks.
- **Libraries** with sorting, filters (unwatched, in progress, favourites, genres, years), an A–Z jump and a quick filter; **Search** across films, shows, episodes, people and collections.
- **The player**: double-tap to skip, hold for 2× (swipe up to keep it), swipe for brightness, volume and seeking with trickplay thumbnails, pinch to fill, 0.25× to 4×, chapters, **Skip Intro**, **Skip Credits**, **Up Next**, an episode list, screen lock, Picture in Picture, AirPlay, playback info and screenshots.
- **Subtitles your way**: size, colour, outline, background, brightness, font and position, two tracks at once, timing adjustment, and online subtitle search through your server.
- **Plays everything your server has**: MP4 and MOV directly; MKV, DTS, TrueHD and the rest repackaged or converted by the server as you watch. HEVC, HDR10, HLG and Dolby Vision where the iPhone supports them.
- **Downloads** to watch offline, as the original or a smaller copy, with subtitles; progress goes back to the server when you're online again.
- **Several servers and users**, password or **Quick Connect** sign-in, and Jellyfin's demo to try it without a server.
- **Liquid glass** on iOS 26 and a floating glass tab bar on iOS 17 and 18; dark, light and Night mode.

## Install

Download **Kinema.ipa** below and install it with **Sideloadly** (Windows, Mac), **AltStore** (Windows, Mac) or **Impactor** (Linux) — or with no computer at all, through **SideStore** installed by **SideInstaller** (only from sideinstaller.net) with **LocalDevVPN** connected. New to this? Follow the step-by-step guide: https://github.com/evropiani/Kinema/blob/main/docs/INSTALL.md

Kinema needs iOS 17 or later and a Jellyfin server (10.9 or later; 10.10 or later for Skip Intro and Skip Credits).
"""####),
]
