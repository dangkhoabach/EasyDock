# EasyDock

![The window switcher on ⌘Tab, then windows snapped to a half and two corners](docs/screenshots/switcher-and-snapping.webp)

Everyday Mac utilities, made easy. A native macOS app (Swift, SwiftUI) that brings a few habits
people miss from Windows to the Mac, and keeps a handful of system tools in one place, most of
them a click away in the menu bar.

<picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/switcher-220-dark.webp"><img src="docs/screenshots/switcher-220-light.webp" alt="The window switcher on ⌘Tab"></picture>

## What it does

- **Click a Dock icon to minimize.** Clicking the icon of the app you are using minimizes its
  windows and brings forward the app you used before it; the next click brings them all back,
  like the Windows taskbar. Hiding the app instead is an option, and some apps can keep the
  usual click. macOS doesn't let other apps minimize windows while Stage Manager is on, so the
  feature stands aside then and says why.
- **A window switcher on ⌘Tab.** Every window with a picture and its title, most recently used
  first, including minimized windows and windows on other Spaces. A quick ⌘Tab goes back to the
  previous window; hold ⌘ to see the list, Tab and the arrows to move, Esc to cancel. It can list
  every desktop's windows, or only the current desktop's: the one on each display, with full-screen
  apps and apps with no window open listed from every desktop. ⌥Tab can be chosen instead, which
  leaves the system's ⌘Tab alone.
- **Window Snapping.** Put the window in front on a half, a quarter, a third, two thirds or a
  sixth of its screen, fill the screen or nearly, center it, make it larger or smaller, move it to
  an edge or to another display, all from shortcuts (⌃⌥ and the arrows, U I J K, 1 to 5, Return,
  M; each can be changed or removed). In the window every position is a picture, with a preview of
  where it puts the window. Pressing a half or a quarter again makes it two thirds, then one
  third, and Restore puts the window back as it was. Windows can also be dropped at a screen's
  edges and corners, with a preview, and each of the ten zones can be given any size; a snapped
  window dragged away gets its size back. Sizes of your own, in percent of the screen, and layouts
  that put several apps' windows back where they were, each with a shortcut. A gap between windows
  is an option.
- **All Apps.** Every app on the Mac in a grid over the whole screen, the way Launchpad showed
  them before macOS 26 dropped it: pages to swipe or drag through, folders that open in place, and a
  search that starts as you type, with or without accents. Drag an app to move it, onto another
  app to make a folder, or to the side of the screen for the next page. It opens with ⌃⌥L, from
  the menu bar panel, or from an icon of its own that you can drag into the Dock, and on a Mac
  that was upgraded it can take over the pages and folders you had before. As an experiment,
  off until you switch it on, a pinch of thumb and three fingers on the trackpad opens it and
  spreading them closes it.
- **Mouse & Trackpad.** Three fingers on the trackpad make a middle click, pressed or tapped, and
  pressed and held they drag with the middle button; apps you choose keep their own three fingers.
  A mouse can scroll the other way than the trackpad, which macOS has one setting for. A middle
  click on a Dock icon opens a new window of the app, and one on a window in the switcher closes
  it. Each is off until you switch it on.
- **Clipboard history.** Text, rich text, images and files, searchable, with pinned items, stored
  encrypted on your Mac. Colors show as swatches, and links and code have their own icon. Open it
  from the menu bar or with ⌘⇧V near the pointer; Return pastes, ⌥Return pastes plain text. Copies
  that password managers mark as concealed are never recorded, and neither is anything copied in
  the apps you exclude (password managers by default). As an option, a screenshot macOS saves as a
  file is copied too, ready to paste. macOS writes the file only once its thumbnail in the corner
  goes, so the copy waits for it; pick EasyDock's thumbnail or none and macOS's is turned off, so
  the copy is at once. EasyDock's thumbnail opens the screenshot on a click, drags into another
  app and goes on a swipe to the right. Works on macOS 14 and later.
- **System.** CPU with its performance and efficiency cores, GPU, memory, disks, battery and its
  health, the battery of a connected mouse, keyboard, trackpad or headphones (each AirPod and the
  case), temperatures, network, and the last hour or day of CPU, memory and temperature. A badge
  beside the title says all is calm or names what needs a look: heat, memory, storage or
  battery. Each drive that reports it shows its health, read from the drive's own record with
  no administrator rights: how much of its life is used, spare space, temperature and errors.
  Alerts when the Mac runs hot or the battery runs low, when a drive's health gets worse, and
  when memory runs short, naming the heaviest apps you aren't using. Apps you choose can be
  quit once they go unused for a while, the normal way: unsaved work asks first.
- **Processes.** Every process on the Mac, after Windows Task Manager. Apps come with their
  helpers as one line that opens to each of them, then the background processes and the
  system's; All Processes lists every one on its own line. CPU as a share of the whole Mac,
  processor time, memory, disk reads and writes, network traffic, graphics processor use, power,
  threads, PID and user; the Mac's totals stand over the columns, and a cell is tinted by how
  much it holds. Choose the columns, sort by any of them, filter by name or PID, pause the
  list, move with the arrow keys. An app that has stopped answering says Not Responding. ⌘I or a
  double-click opens the details of a line: its last two minutes of CPU and memory, what it
  uses now, its totals since it started, its parent, path and command. Quit, Force Quit,
  Suspend and Resume ask first and reach your own processes; Reveal in Finder and copying the
  name, PID or path are in the context menu.
- **Always on Top.** ⌃⌥T keeps the window you are using above the others, as PowerToys does
  on Windows. macOS doesn't let an app put another app's window above the one in use, so
  EasyDock shows a live copy of the pinned window above the others while you work elsewhere;
  click the copy to use the window. Up to three windows, each staying on its own desktop.
- **Color Picker.** ⌃⌥C opens the system's magnifier; the color under the pointer is converted
  to sRGB, so the value matches the web, and copied as HEX, RGB, HSL, SwiftUI or NSColor. Hold
  Shift to keep picking. The last 20 colors stay in the menu bar panel, with the ones you pin;
  named palettes copy as CSS variables, JSON, a SwiftUI extension or Tailwind 4, and a contrast
  check gives the WCAG ratio of a text color on a background.
- **QR Scan.** ⌃⌥Q reads every QR code and barcode on your screens at once, small ones
  included; with several you pick one by its number, and with none you drag around a code to read
  it enlarged. Pictures and PDFs are read from Finder's right-click menu, the Drop Zone or the
  clipboard history, and a camera window reads codes you hold up, from the Mac's camera or an
  iPhone used as one. Links never open on their own and show a warning when they look wrong;
  Wi-Fi codes join the network, bank transfer codes (VietQR) show the bank, account and amount,
  and contacts, events, mail and places open in their apps. Codes in new screenshots can be
  found as you take them, and any text can be made into a QR code. The last ten results stay in
  the menu bar panel until EasyDock quits.
- **Drop Zone.** A shelf above every window for files, pictures, links and text while you go to
  where they belong: shake a file as you drag it, drag it onto the notch, or press ⌃⌥Z. Drag the
  items out one by one or all at once.
- **Quick Convert.** From Finder's right-click menu or the Drop Zone: pictures to WebP, AVIF,
  HEIC, JPEG or PNG at a size you choose, with or without their camera and location details;
  videos to MP4, H.264 or HEVC, or their sound to M4A. Every result is a new file next to the
  original.
- **Extract.** RAR, 7z and the other archives macOS can't open, from a double-click, Finder's
  right-click menu or the Drop Zone: RAR and 7z with or without a password, whole or split into
  parts, and ZIP, TAR, GZ, BZ2, XZ, ZST, CAB, ISO, ARJ and LZH. The contents go next to the
  archive and nothing is replaced; a password is asked for only when one is needed and is never
  kept. Names in ZIPs made by older Windows tools come out in their own language. 7-Zip does the
  unpacking, in a sandbox that can only read the archive and write next to it, and everything
  that comes out keeps the archive's quarantine, so Gatekeeper still checks a downloaded app.
- **Compress.** Files and folders into ZIP, 7z, TAR.GZ, TAR.XZ, TAR.BZ2 or TAR, from Finder's
  right-click menu or the Drop Zone: fast, balanced or smallest, with a password (AES-256; a 7z
  hides its file names too), split into parts for mail or a FAT32 disk, and one archive for each
  item if you like. Unlike Finder's Compress, a ZIP's names read right on Windows, accents
  included, and Finder's `.DS_Store`, `._` files and `__MACOSX` folder are left out. The archive
  goes next to the items and nothing is replaced. 7-Zip does the work, in a sandbox that can only
  read what you chose; links are kept as links, never followed.
- **Archives.** Open an archive like a folder instead of unpacking all of it: browse and search
  what is inside, look at a file with Quick Look, and take out only what you pick, with a button
  or by dragging it to Finder. Files can be added to a ZIP, 7z or TAR and items deleted from
  one; the change is made on a copy, the copy is tested, and only then does it take the
  archive's place, with the archive as it was in the Trash. A double-click on an archive
  extracts it or opens it this way, as you choose in Settings; holding Option does the other.
- **Keep Awake.** Keeps the Mac and its display awake until you turn it off or for 15 minutes to
  4 hours, or while apps you choose are open; the display can be left to sleep. It stops on
  battery at a level you choose, and the menu bar icon shows a cup while it is on. ⌃⌥A turns
  it on and off. A session carries on when EasyDock starts again on its own, as after an update.
- **App Volume.** A volume of its own for each app that plays sound: turn the music down and
  leave the call as it is, or mute one app. An app keeps its volume the next time it opens, and
  an app at 100% is not touched at all. On macOS 14.4 and later. Above the apps, the Master
  Volume of the output in use, as the volume keys set it.
- **Menu bar panel.** Switches for each feature, the clipboard history, the Mac's vitals and
  the busiest apps, the process list, the tools, the volume of each app and a button for All
  Apps, opened from the menu bar or with ⌃⌥D. The icon can show the CPU.
- English and Vietnamese, light and dark appearance. Opened at login, it stays in the menu bar.

Cleanup, EasyDock's cleaner until 1.11, is now an app of its own:
[CleanAway](https://github.com/dangkhoabach/CleanAway). It brings over the schedule, the
history and what EasyDock moved to the Trash the first time it opens.

<picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/allapps-200-dark.webp"><img src="docs/screenshots/allapps-200-light.webp" alt="All Apps: a page of apps over the whole screen, with the search field above and the page dots below"></picture>

<table>
  <tr>
    <td width="50%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/history-220-dark.webp"><img src="docs/screenshots/history-220-light.webp" alt="The clipboard history next to the pointer"></picture></td>
    <td width="50%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/menubar-220-dark.webp"><img src="docs/screenshots/menubar-220-light.webp" alt="The menu bar panel"></picture></td>
  </tr>
  <tr>
    <td width="50%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/dropzone-220-dark.webp"><img src="docs/screenshots/dropzone-220-light.webp" alt="The Drop Zone shelf holding five files"></picture></td>
    <td width="50%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/convert-220-dark.webp"><img src="docs/screenshots/convert-220-light.webp" alt="Quick Convert with pictures and a video"></picture></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/extract-220-dark.webp"><img src="docs/screenshots/extract-220-light.webp" alt="Extract: two archives done and one asking for its password"></picture></td>
    <td width="50%" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/compress-220-dark.webp"><img src="docs/screenshots/compress-220-light.webp" alt="Compress: two folders and a PDF about to go into one ZIP"></picture></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/archive-220-dark.webp"><img src="docs/screenshots/archive-220-light.webp" alt="An archive open in its window: folders and files with their sizes, two of them chosen"></picture></td>
    <td width="50%" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/drives-220-dark.webp"><img src="docs/screenshots/drives-220-light.webp" alt="The System page: memory, storage with the health of each drive, temperature and network"></picture></td>
  </tr>
</table>

<picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/snap-220-dark.webp"><img src="docs/screenshots/snap-220-light.webp" alt="Window Snapping: halves and quarters on Control-Option shortcuts"></picture>

<picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/mouse-220-dark.webp"><img src="docs/screenshots/mouse-220-light.webp" alt="Mouse &amp; Trackpad: the middle click with three fingers, the direction of a mouse's wheel, and what a middle click does on the Dock and in the switcher"></picture>

## Requirements

macOS 14 Sonoma or later, Apple silicon or Intel.

| Permission | Used for | Without it |
| :--- | :--- | :--- |
| Accessibility | Dock clicks, the window switcher, window snapping, Mouse & Trackpad, pasting from the clipboard history, pinning a window | Those stay off; the rest works |
| Screen Recording | Pictures of windows in the switcher, the copy of a pinned window, reading QR codes on screen | The switcher shows app icons instead, windows can't be pinned, and codes are read only from pictures and the camera |
| System Audio Recording | App Volume: the sound of an app you turned down is taken and played back quieter | Asked when you allow it in App Volume; until then every app plays at its own volume |
| Camera | Reading a code you hold up, only while the Scan with Camera window is open | Asked the first time that window opens; the other ways of reading codes still work |
| Notifications | System alerts, codes found in new screenshots, memory running short | Asked when you turn one of them on, or the first time memory runs short |

From macOS 27.3, macOS no longer asks for the Accessibility permission when an app needs it.
In System Settings, under System & App Protection Override, press +, choose EasyDock under
Recently Requested, and then Override System Protections. EasyDock shows these steps wherever
the permission is missing, and says so when it has been allowed for some apps only: its window
features need the whole Mac.

EasyDock is not sandboxed: reading other apps' windows, the Dock and the system's ⌘Tab setting
is not possible from the sandbox.

## Install

Download the latest version from
[apps.dangkhoabach.vn/easydock](https://apps.dangkhoabach.vn/easydock) or from
[Releases](https://github.com/dangkhoabach/EasyDock/releases), and drag EasyDock to Applications.

- The app is signed with an Apple Development certificate, not a Developer ID, and is not
  notarized, so macOS blocks the first launch. Open it once from
  **System Settings → Privacy & Security → Open Anyway**.
- On first launch, allow **Accessibility** and **Screen Recording** when asked; the table above
  says what each is for. Both carry over to every update.
- Updates arrive through **Check for Updates…** (in the menu bar panel, or right-click the
  menu bar icon), signed with the release key.
  Quitting EasyDock gives ⌘Tab back to macOS.

## Privacy

- No account, no telemetry, no analytics. The only network request is the update check
  (Sparkle) to `updates.dangkhoabach.vn`, which can be turned off in Settings.
- The clipboard history never leaves your Mac. Every item is sealed with AES-GCM under a key
  kept in your login Keychain, so the database holds no copied text in clear, and deleted items
  are overwritten. Clearing the history deletes the key too, so an old backup of the database
  can't be read.
- Logs (`log stream --predicate 'subsystem == "com.dangkhoabach.easydock"'`) carry app
  identifiers and counts, never what was copied or a window's title.
- QR codes are read on your Mac with Apple's frameworks. The screen and camera pictures are never
  saved, and the last ten results live only in memory until EasyDock quits. Copying a Wi-Fi
  password or a two-factor key keeps it out of the clipboard history.
- App Volume takes the sound of the apps you turned down or muted, changes its volume and plays
  it straight back. Nothing of it is recorded, kept or sent anywhere, and the sound of an app at
  100% never passes through EasyDock. macOS shows its recording indicator in the menu bar while
  an app you turned down plays.
- All Apps keeps where you put each app, in EasyDock's database on your Mac, and no record of
  what you open. The arrangement the grid of macOS 15 left behind is read from a copy, and only
  when you ask for it. The pinch that opens it, when you switch it on, reads where the fingers
  are on the trackpad: only how far apart they were as the hand came down is held, in memory,
  until the hand leaves. Nothing of it is stored, logged or sent.
- A drive's health is read on your Mac. Its serial number is used only to tell drives apart
  while EasyDock runs: it is not stored and not logged.
- A file you look at inside an archive is taken out to a temporary folder first, which is
  emptied when the archive's window closes and when EasyDock starts.
- A saved window layout keeps each window's title, to find the window again, in EasyDock's
  database on your Mac.

## Undocumented macOS calls

Some features have no public API. Every such call is in one file,
[`PrivateAPIs.swift`](EasyDockApp/Platform/PrivateAPIs.swift), looked up by name when the app
runs: if a future macOS removes one, the feature that needs it turns itself off instead of
crashing. One feature goes another way: the health of an NVMe drive comes from the plug-in the
drive itself names, loaded through IOKit in
[`DriveHealthReader.swift`](EasyDockApp/System/DriveHealthReader.swift). A drive without one,
or one that answers differently, shows that its health can't be read.

| Call | Why |
| :--- | :--- |
| `CGSSetSymbolicHotKeyEnabled`, `CGSIsSymbolicHotKeyEnabled` | Turn the system's ⌘Tab off while the switcher replaces it, and back on |
| `SLSMainConnectionID`, `SLSCopySpacesForWindows`, `SLSGetActiveSpace` | Tell real windows apart and find the ones on other Spaces |
| `SLSCopyManagedDisplaySpaces` | Which desktop each display shows, and which Spaces are full-screen apps, for the current desktop option |
| `_AXUIElementGetWindow`, `_AXUIElementCreateWithRemoteToken` | Match an Accessibility window to a window number, and reach windows on other Spaces |
| `GetProcessForPID`, `_SLPSSetFrontProcessWithOptions`, `SLPSPostEventRecordTo` | Bring one particular window forward, not just its app |
| `responsibility_get_pid_responsible_for_pid` | Count an app's helper processes with it in Processes and when memory runs short, and give them their app's volume |
| `SLSEventIsAppUnresponsive` | Whether an app has stopped taking its events, for Not Responding in Processes |
| `TCCAccessPreflight`, `TCCAccessRequest` | Know whether System Audio Recording is allowed, and ask for it: a tap made without it plays silence in the app's place |
| The `NVMe SMART Capable` plug-in and its `SMARTReadData` | The health record of an NVMe drive, the one `smartctl` reads, with no administrator rights |
| `MTDeviceCreateList`, `MTRegisterContactFrameCallback`, `MTUnregisterContactFrameCallback`, `MTDeviceStart`, `MTDeviceStop` | Where the fingers are on the trackpad, to tell the pinch that opens All Apps while another app is in front. Only while that switch is on, and with no permission asked |
| `CGEventCopyIOHIDEvent`, `IOHIDEventGetSenderID` | Which device a scroll or a press came from, to tell a Magic Mouse from a trackpad. Without them, whatever scrolls as a trackpad does counts as one |
| `IOPSCopyPowerSourcesByType` | The battery of connected mice, keyboards and headphones, as `pmset -g accps` lists them, with no Bluetooth permission |

The system's ⌘Tab setting is shared by the whole system and outlives the app, so EasyDock turns
it back on when it quits, and a small watcher (the same executable, run a second time) does so
even if the app is killed. While a password field has secure input on, ⌘Tab is handed back to
the system.

## Limitations

- With Stage Manager on, the Dock click does nothing extra, and the switcher shows each window
  as it looked the last time its app was in front. A pinned window's copy shows it as it was
  when you left it: macOS stops drawing the windows in the strip.
- Window Snapping moves windows between displays, not between desktops: macOS gives other apps
  no way to do that. macOS also tiles windows dropped at the screen edges, so dragging to the
  edges is off until you turn it on, and EasyDock asks you to turn macOS's off then. A window
  that won't go as small as asked keeps the side it was sent to, and its global shortcuts take
  ⌃⌥ and the arrows from other apps; remove any you need elsewhere.
- App Volume: an app you turned down is heard about a hundredth of a second later than it
  plays, and as a stereo mix on a surround output. The tabs of a browser share its volume, and
  sounds of the system that belong to no app have no slider. A helper process an app starts
  while it plays is heard at full volume for a moment, until macOS reports it. If EasyDock is
  killed, the apps are back at full volume at once. Written and tested on macOS 27.
- With the lid closed on battery and no external display, the Mac sleeps even with Keep Awake
  on; stopping that takes administrator rights.
- ⌘⇧V is also "paste and match style" in some apps; change the shortcut in Settings if you
  use that.
- A password copied by a browser extension counts as copied in the browser, unless the
  extension marks it as concealed, as most password managers do.
- Text over 1 MB and images over 40 megapixels are not kept in the clipboard history.
- Processes: macOS tells an app without administrator rights less about the processes of the
  system and of other users. EasyDock reads their processor time and memory through `ps`, and
  that memory is the resident size, not the footprint Activity Monitor shows; their disk use and
  threads show a dash, and so does every figure of `kernel_task`. They can't be quit or
  suspended from EasyDock. Network traffic is counted by macOS's own `nettop`, which runs only
  while the page is open. Power is what the processor spends on a process, read on Apple
  silicon and for your own processes; the time on the graphics processor is read on Apple
  silicon too. Not Responding is the window server's word, which comes some seconds after an
  app stopped taking clicks or keys, and never for an app nobody touches.
- All Apps shows the apps in `/Applications`, `/System/Applications` and `~/Applications`, three
  folders deep. It has no hot corner, apps can't be deleted from it or dragged from it into
  the Dock, and its icon gets into the Dock only by your own hand: macOS gives other apps no
  supported way to add one. The arrangement of the grid macOS 15 had can be brought over only
  where macOS still keeps its file. The pinch is an experiment: macOS answers the same
  gesture with its own Apps, so both open unless Apps and Show Desktop are turned off in
  System Settings › Trackpad › More Gestures, and a later macOS may take away what it reads
  the trackpad with, in which case the switch is no longer shown.
- Mouse & Trackpad: with Three finger drag on in System Settings, pressing with three fingers is
  left to it and only tapping makes a middle click. An app opens a new window from the Dock only
  if it has a command for one in its menus; the others come to the front. Scrolling sent by
  another program, a remote desktop or a mouse's own driver, keeps the direction it was given.
- Drive health: only NVMe drives that answer without administrator rights. The built-in drive
  of an Apple silicon Mac does; drives in most USB enclosures, SATA drives and disk images
  don't, and say so. A drive answers one program at a time, so while another app reads it
  EasyDock shows the last record it has.
- Quick Convert writes what macOS and libwebp can: no WebM, MKV or AVI.
- Extract doesn't read LZ4. A link inside an archive that leads outside it is left out.
- Compress makes no RAR (only RARLAB's own software may) and no ZST (7-Zip only reads it).
  Finder tags and other Mac-only details aren't kept. A ZIP password is letters without accents,
  digits and symbols, as 7-Zip writes ZIPs; a 7z takes any. Finder and Windows Explorer can't
  open a ZIP with an AES-256 password: whoever gets one needs 7-Zip, WinRAR or The Unarchiver.
  Names in a TAR are kept as macOS wrote them.
- Archives: files are added and items deleted only in a ZIP, 7z or uncompressed TAR that is in
  one piece, has no password, and whose names are UTF-8: not RAR (only RARLAB's own software may
  write one), not `.tar.gz` and the like, which would have to be made again from the start. A
  change needs room for a second copy of the archive beside it. Looking at a file inside takes
  it out to a temporary folder first, so a very large one takes a moment.
- 7z files stay with Archive Utility, macOS's own app for them, and archives you set to another
  app in Finder's Get Info stay with it; one click in Tools › Extract opens them with EasyDock.
  Finder can keep showing the previous app's icon on archives it showed before, until macOS's
  icon cache is cleared.

## How it works

- **`EasyDockCore`** (Swift package: Foundation, CryptoKit and GRDB): settings, the clipboard
  store and its encryption, the Dock click decision, the switcher's order, the scheduler,
  system history, Keep Awake's rules, color formats and palettes, the rules of
  Always on Top, the Drop Zone's shake and shelf, Quick Convert's names and the WebP encoder,
  the memory rules, what Extract works out: an archive's format from
  its first bytes, its parts, where its contents go, 7-Zip's output and ZIP names written in a
  Windows code page, and what Compress asks 7-Zip for: its arguments for each format and level,
  the archive's name and parts, and the names made NFC, and where Window Snapping puts a
  window: each size, the zones at the screen edges, moving across displays and matching a
  layout's windows, and for App Volume: the app each audio process belongs to, which apps
  need their sound taken, and the arithmetic of the audio callback, and for the archive
  window: the tree of what an archive lists and what a change asks 7-Zip for, what an NVMe
  health record means, and for All Apps: which apps there are, the pages and folders and every
  way to change them, where each icon stands on a screen, the search, the arrangement the
  grid of macOS 15 kept, and what tells a pinch or a three-finger tap from the
  other things a hand does on a trackpad, a mouse's scrolling from a trackpad's, and an app's New
  Window command from the rest of its menus. It is tested headless.
- **`EasyDockApp`** (SwiftUI and AppKit): the menu bar panel, the main window, event taps,
  Accessibility, ScreenCaptureKit, Core Audio process taps, power assertions and the system
  readers. The grid of All Apps is drawn with Core Animation layers in a panel that takes the
  keys without bringing EasyDock forward.
- **`EasyDockAllApps`**: the icon of All Apps for the Dock, `Contents/Helpers/All Apps.app`. It
  asks EasyDock to show or hide the grid and quits.
- GRDB, Sparkle and libwebp (through SDWebImage's `libwebp-Xcode` package, for writing WebP)
  are pinned in `Package.resolved`. 7-Zip 26.06 is built from its unmodified source in
  [`ThirdParty/7-Zip`](ThirdParty/7-Zip/README.md) and runs as a separate program,
  `Contents/Helpers/7zz`. Their licenses are in Settings ›
  Third-Party Software and in
  [`ThirdPartyNotices.txt`](EasyDockApp/Resources/ThirdPartyNotices.txt).

## Build from source

Requirements: Xcode 26 or later.

```zsh
cp Local.xcconfig.example Local.xcconfig   # then pick a signing identity in it
open EasyDock.xcodeproj
```

`Local.xcconfig` (gitignored) is the project's base configuration, so the build fails until it
exists rather than silently picking an identity. The example explains the three choices:
ad-hoc signing builds but makes macOS ask for the permissions again after every build,
`./scripts/create-signing-cert.sh` makes a self-signed identity that keeps them, and an Apple
Development certificate also keeps the Keychain from asking for the clipboard key again.

Tests:

```zsh
cd EasyDockCore && swift test   # 446 tests
xcodebuild test -project EasyDock.xcodeproj -scheme EasyDockApp -destination 'platform=macOS'   # 171 tests
```

The first build also compiles 7-Zip, in about ten seconds for each architecture.

The app icon is `EasyDockApp/Resources/AppIcon.icon`, an Icon Composer document with a default,
a dark and a one-color look; macOS 26 and later pick one by the icon style set in System
Settings, and earlier versions show the default. The pictures in `AppIcon.appiconset` are drawn
by code, `swift scripts/generate-app-icon.swift`, and show the default look too. The icon All
Apps has in the Dock, `EasyDockAllApps/AppIcon.icon`, has the same colors and layers of its
own, drawn by `swift scripts/generate-all-apps-icon.swift`. Releases are built, verified and
packaged locally: see [docs/release.md](docs/release.md).

## Forking

Change these before you ship your own build, so it doesn't share data or updates with the
official app:

- `PRODUCT_BUNDLE_IDENTIFIER` in the Xcode project.
- `SUFeedURL` and `SUPublicEDKey` in `EasyDockApp/Info.plist`, with your own Sparkle key.
- The Keychain service in `EasyDockApp/Clipboard/ClipboardKeyStore.swift`.

## Security

Please report vulnerabilities privately, as described in [SECURITY.md](SECURITY.md).

## Contributing

Issues are welcome. This is a personal project, so pull requests are read but may not be
merged.

## Credits

The film and the forest picture in the animation at the top are from
[Sprite Fright](https://studio.blender.org/projects/sprite-fright/) by Blender Studio
([CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)).

Launchpad is a trademark of Apple Inc. EasyDock is not affiliated with Apple.

## License

[MIT](LICENSE) for the source code. The EasyDock name and app icon are not covered by the
license; use your own for a fork.
