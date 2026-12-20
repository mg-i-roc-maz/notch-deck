# NotchDeck

A macOS panel that drops down from the notch when the pointer rests on it, and closes when the pointer leaves.
On screens without a notch, touch the top edge at the centre. Italian or English, following the system.

## What is inside

The NotchDeck icon in the menu bar holds Open at login, updates and Quit. Next to it appears what is going on: a focus session, a guided break, a VPN connecting, an update or the sleep timer with the time left, and the connected VPNs. When there is more than one they take turns, sliding up every few seconds; the menu lists them all.

Move between sections with the icon bar at the bottom of the panel. Each section has its own colour: the selected tab takes it, hovering a tab shows its name, and a tab can show what waits inside (a meeting about to start, overdue tasks, a Health reminder, files on the shelf, a VPN connecting, a translation on its way). Each section can be turned on or off in **Settings** (the gear icon).

Every section shares the look of Health: a banner at the top with what is happening now or next, rings and bars that draw themselves, a timeline of done, now and next, and tiles that lift under the pointer. With Reduce Motion on, only fades remain.

- **Today**: next meeting (with a Join button), focus timer, CPU and RAM, quick note.
- **Calendar**: upcoming events and reminders, search by title, place, notes or calendar, filters (events, reminders, overdue), countdown and details. A window shows the whole month.
- **To do**: add, complete, edit, delete and restore tasks, synced with macOS Reminders. Deleted tasks stay in a local trash for the days set in Settings. A window gives more room.
- **Notes**: several notes, saved as you type. A window gives more room.
- **Language**: quick translator and live English proofreader. Translation starts when you pause typing; the language is detected (Italian goes to English, anything else to Italian) or you pick the target. The proofreader is one text field: when you pause, the finished sentences are corrected in place, each corrected word is underlined in green and a small tip says what was wrong; ⌘Z undoes. Pick the engine at the top: **Native** uses Apple's translation (macOS 15+) and the macOS spelling and grammar checker, on this Mac; **AI** uses Claude Code if it is installed, otherwise Codex, with the sign-in you already have, and sends only new or changed sentences to that service.
- **Shelf**: drop files on the panel to keep them at hand, then drag them into any app or share them with AirDrop, Messages, Mail and more. **Tools** works on the selected files, or all of them, grouped by kind. PDF: merge (images and documents too, in shelf order; right-click a file to move it), split, keep some pages, rotate, compress, pages as images, text (read from scans too), add or remove a password. Images: convert to PNG, JPEG, HEIC, TIFF, GIF, BMP or PDF, resize, lighten, rotate, flip, text, a copy without EXIF metadata and location. Documents (Word, RTF, ODT, HTML, text, Markdown): to PDF, Word, RTF, text or HTML. Any file: ZIP, extract archives (ZIP, TAR, GZ, 7Z, RAR), rename with a name and a number, duplicate, copy the path, info. Results go to Downloads and join the shelf selected, ready to share; the originals are never changed, except by renaming. Everything runs on this Mac. Documents become PDF with their text and basic formatting, not Word's exact layout.
- **Day progress**: today's events and reminders on one timeline, with an optional bedtime.
- **Health**: a program that tells you when to drink, stretch your legs, step away from the screen, rest your eyes (20-20-20), check your posture and breathe. Pick a rhythm (Balanced, Deep focus, Active, Light) or set each interval in Settings. Reminders come in one of two ways: a macOS notification with Done and Later, or only in the notch, where the reminder waits at the top of Health and a small dot next to the notch says one is there. The menu bar icon breathes while a reminder waits. Reminders come only during the workday, while you are at the Mac and outside calendar meetings; with Do Not Disturb or another Focus on, NotchDeck shows nothing and keeps one waiting reminder of each kind for when you are back. Recognising Do Not Disturb needs Full Disk Access (macOS gives apps no other way to read it). Also rings for breaks, water and mindful minutes and guided move, breathing and stretch breaks. Five minutes away from the keyboard count as a break.
- **Screen time**: time in the foreground app by category, top apps and app switches. Idle time is not counted.
- **System**: CPU, memory and storage, the heaviest caches to move to the Trash, and emptying the Trash. If Docker is installed (Docker Desktop, Homebrew, OrbStack or Colima), a Docker tab next to the caches shows how much images, containers, volumes and build cache take and how much can be freed. Tick what to free (or **All**): images prunes the unused images, containers the stopped containers and unused networks, volumes the unused volumes (named ones too, with their data), build cache all of it. Pruning goes in order: stopped containers first, then images, then volumes and build cache; ticking images or volumes ticks the stopped containers too, since an image or volume a container still holds cannot be pruned. **Free** asks for confirmation, listing what will be deleted. If Docker is not running, the tab offers to start it.
- **Develop**: foreground command of each terminal, switches for your [HostsSwap](https://github.com/mg-i-roc-maz/hosts-swap) profiles, Claude and Codex usage limits, connect and disconnect for Tunnelblick, system VPNs (WireGuard app, IKEv2, L2TP) and wg-quick. A VPN connected outside the app shows as connected too, including an `openvpn` started by hand, which the panel can stop with an administrator password. Click a terminal, or its ▶ button, to bring it to the front.

Health and screen time data stay on this Mac, in `~/Library/Application Support/NotchDeck`.

The key next to a Tunnelblick configuration opens the automatic login form inside the panel, with the code the app would send right now so you can check it against the one in Passwords. Then one click, Touch ID, and the app sends the fixed part plus the current TOTP code. Every access to that Keychain item, to connect, edit, save or remove, asks for Touch ID or the Mac password first. Username, fixed part, TOTP setup key and the code order are saved together as one item in your login Keychain (service `it.rocco.notchdeck.vpn`, account: the configuration name); only the names of the configured VPNs go to the app's preferences. The form opens empty; for a configuration already set up, **Edit** asks for Touch ID and fills it with the saved values, so you can change one and keep the rest. Nothing is saved while the Mac has no login password; if the password is removed later, the saved login is not used and the configuration connects the usual way. Apps cannot read codes stored in Apple Passwords, so the setup key has to be entered once. Keeping it on the same Mac weakens the second factor: check that your organisation allows it.
After connecting, the app deletes the credentials Tunnelblick holds for that configuration, including any you saved there yourself. If the Keychain no longer gives the login back (for example you denied access after an update), the configuration connects the usual way and Tunnelblick asks for the password.

Switching a hosts profile or a wg-quick tunnel asks for an administrator password. The app checks for updates once a day and installs them on request.

## Install

Apple Silicon, macOS 14+. Download `NotchDeck-arm64.zip` from the latest release, unzip it and move the app to Applications.
The app is not notarized: the first time, open it from System Settings > Privacy & Security > Open Anyway.

macOS will ask for access to Calendar, Reminders, Location, Notifications (if Health reminders come as notifications), to the Claude Code item in the Keychain and to control Tunnelblick, Terminal and Notes. The app is not signed with a stable identity, so after an update macOS may ask again for the Keychain items of automatic VPN login.

## Build

    xcode-select --install
    bash build.sh
