# Browser Isolator (BrowserIsolator)

Run multiple isolated Chrome profiles on one Mac. Each profile has its own cookies, LocalStorage, passwords, and login state, so you can manage multiple accounts without constantly signing in, signing out, or switching browser profiles.

[中文](README.md) | [English](README.en.md) | [日本語](README.ja.md)

BrowserIsolator has a narrow goal: reliable local browser profile isolation. It is not a full anti-detection platform and does not promise to bypass website risk controls. It simply keeps browser profiles clearly separated for everyday multi-account workflows.

## Features

- **Isolated profiles**: each profile uses its own Chrome data directory, keeping login state, cookies, cache, and extension settings separate
- **Quick control**: start or close profiles from the main panel or menu bar, double-click a profile row to start it, and close all profiles at once; closing waits for Chrome to exit so profile locks are released cleanly
- **Profile details**: the main list focuses on name, status, and last opened date; the right-side inspector shows disk usage, profile path, run mode, actions, and advanced details. Debug ports appear only in advanced details when applicable
- **Remembered layout**: the main window size, position, and sidebar width are restored the next time the app opens
- **Custom names and notes**: name a new profile when creating it, rename it later, or add a short note for account, client, or workflow details
- **Safe deletion**: type `Delete` to move a profile’s data to Trash
- **Collection enabled for new profiles**: new profiles expose a local CDP port bound to `127.0.0.1` without page script injection; existing profiles keep their settings, and collection can be disabled individually
- **Optional Variation Mode**: enable lightweight variation per profile in Settings; enabled profiles inject stable `navigator.hardwareConcurrency` and `navigator.deviceMemory` values on next launch
- **External link routing**: set BrowserIsolator as the system default browser and choose which profile should receive links opened from other apps; if no target is available, the app prompts instead of dropping the link
- **Automatic browser setup**: downloads official Google Chrome on first launch into the app's own data directory
- **Settings panel**: view Chrome status, data folders, external-link behavior, language, appearance mode, advanced-detail display options, version updates, author contact, and feedback links
- **Config recovery**: if `config.json` is corrupt or unreadable, BrowserIsolator loads defaults and tries to preserve the bad file as a timestamped backup
- **Local-first**: configuration, browser files, and profile data stay on your Mac; BrowserIsolator does not upload or collect user data
- **3 languages**: 中文, English, 日本語

## Requirements

- macOS 13 Ventura or later
- Apple Silicon Mac (M1 or later)

The current release is built for `arm64-apple-macosx13.0` and does not support Intel Macs.

If you need a Windows version, see the related project: [MoeMoeGit/ChromeIsolator](https://github.com/MoeMoeGit/ChromeIsolator).

## Installation

### Option 1: Download the DMG

1. Open the [Releases](https://github.com/vivalucas/BrowserIsolator/releases) page and download the latest `BrowserIsolator.dmg`
2. Open the DMG and drag `BrowserIsolator.app` into Applications
3. On first launch, macOS may show "cannot verify the developer" or "app is damaged". This is Gatekeeper blocking an unsigned / non-notarized app. Run:

   ```bash
   xattr -cr /Applications/BrowserIsolator.app
   ```

   Then open the app again. You can also right-click the app in Finder, choose Open, and confirm in the dialog.

Future app updates can be checked from **Settings -> About -> Check for Updates**. BrowserIsolator uses Sparkle to fetch updates from GitHub Releases; the first install still starts from the Releases DMG.

### Option 2: Build from source

To build only the executable:

```bash
cd BrowserIsolator
swift build -c release -Xswiftc -target -Xswiftc arm64-apple-macosx13.0
```

Output:

```bash
BrowserIsolator/.build/release/BrowserIsolator
```

To package a double-clickable `.app`:

```bash
./build.sh
```

The app is generated at the repository root as `BrowserIsolator.app`.

## Browser Engine

BrowserIsolator uses its own copy of official Google Chrome. It does not read or modify the Chrome you use every day.

On first launch, Chrome is downloaded to:

```text
~/Library/Application Support/BrowserIsolator/Chromium/Google Chrome.app/
```

The download is about 237 MB. BrowserIsolator checks the download response and Chrome executable before opening the profile management panel.

### macOS may block automatic installation

macOS may show a Privacy & Security prompt saying the app was blocked from modifying apps on your Mac. This can happen because BrowserIsolator copies Chrome into its own Application Support directory; if you trust this app, allow it so the bundled Chrome installation can finish.

To fix it:

1. Open **System Settings -> Privacy & Security -> App Management**
2. Allow BrowserIsolator
3. Reopen the app and it will continue installation

### Manual Chrome installation

If automatic download fails:

1. Download [Google Chrome](https://www.google.com/chrome/) or the direct [Chrome DMG](https://dl.google.com/chrome/mac/universal/stable/GGRO/googlechrome.dmg)
2. Open the DMG and copy `Google Chrome.app`
3. Place it in:

   ```text
   ~/Library/Application Support/BrowserIsolator/Chromium/
   ```

Final path:

```text
~/Library/Application Support/BrowserIsolator/Chromium/Google Chrome.app
```

Then reopen BrowserIsolator.

## Usage

- **Start**: click Start on a profile row, double-click a profile row, or use the right-side inspector; if Chrome is unavailable, the port is busy, or the profile is locked, the error appears in the inspector
- **Close**: click Close on a running profile; the row briefly shows Closing until Chrome exits
- **Close all**: use the circled stop icon in the toolbar; the app waits for all profiles to exit
- **Add**: click the plus in the toolbar or press Command-N. The name is optional. Cancel leaves no new profile
- **Rename**: right-click a profile and choose Rename
- **Notes**: add a short note from the inspector or the profile context menu to record account, client, or purpose
- **Details**: select a profile and use the right-side inspector to view the profile path, run mode, errors, actions, and advanced details
- **Delete**: right-click a stopped profile and choose Delete; type `Delete` to confirm, then its data is moved to Trash
- **External links**: use Settings -> General -> External Links to choose which profile receives links opened from other apps, and optionally set BrowserIsolator as the default browser. If the browser profile is not ready yet, or if no usable profile exists, the app shows the link and lets you copy it; when no profile is available, it can also open the main panel
- **Settings**: use the toolbar gear to open data folders, copy paths, view Chrome version, redownload Chrome, configure external links, change language or appearance mode, check for updates, open the release page, view author contact, or submit feedback. Redownloading Chrome is available only when no profile is starting, running, or closing
- **Variation Mode**: enable it per profile in Settings. Running profiles cannot be changed; close them first and restart for the change to take effect
- **Language**: open Settings → General or use the menu bar
- **Menu bar**: start, close, close all profiles, change language, check updates, or open the main panel

Use **Fixed Order** or **Last Opened** at the top of the profile list. Fixed Order follows profile numbers. Last Opened puts the most recently opened profile first. The app remembers your choice and applies it within each menu bar group. Click once to select a row, then use ↑ and ↓ to change the selection. Profiles with Variation Mode enabled expose their remote debugging port only in advanced details while running.

## Data Location

All data is stored at:

```text
~/Library/Application Support/BrowserIsolator/
├── config.json          # profiles, custom names, and notes
├── Chromium/
│   └── Google Chrome.app/
└── Profiles/
    ├── p1/
    ├── p2/
    └── p3/
```

To fully remove all data after uninstalling, delete the entire `BrowserIsolator` directory.

If `config.json` is corrupt or cannot be read, BrowserIsolator shows an alert, loads the default configuration, and tries to preserve the original file as `config.corrupt-<timestamp>.json`.

## FAQ

### Why not use my existing Chrome?

To avoid touching your daily browser. BrowserIsolator uses its own Chrome copy and its own profile folders, separate from your bookmarks, cookies, passwords, and extensions.

### Can it prevent account bans?

No guarantee. BrowserIsolator focuses on local data isolation and offers light Variation Mode only when you enable it. Website risk-control systems vary widely, and this project does not promise detection bypass.

### What does Variation Mode do?

New profiles, including those created on first launch, enable Collector Mode by default. This permits local collection tools to connect; it does not start collection or inject page scripts. Existing profiles retain their settings, and legacy configurations without the collector field still decode as disabled. You can disable collection under Settings → Advanced → Collector & Variation Modes → Manage Modes. Variation Mode remains off by default.

If you enable Variation Mode for a profile in Settings, the next launch uses Chrome DevTools Protocol to inject scripts that set:

- `navigator.hardwareConcurrency`
- `navigator.deviceMemory`

Values are generated from the profile number and remain stable across restarts. BrowserIsolator periodically synchronizes current Chrome DevTools Protocol page targets, so newly opened tabs are injected too. This is lightweight variation, not full device simulation.

Running profiles cannot switch this mode because it affects Chrome launch arguments and CDP usage. Close the profile, change the setting, then start it again.

### Does video playback work?

Yes. The app uses official Google Chrome, so mainstream video sites and common codecs work normally.

### Does Chrome update automatically?

No. To update Chrome manually, use **Settings -> Browser & Data -> Redownload Chrome** first. All profiles must be stopped and must not be starting or closing.

You can also delete:

```text
~/Library/Application Support/BrowserIsolator/Chromium/
```

The next launch downloads Chrome again.

### Does BrowserIsolator update automatically?

It supports in-app update checks. Use Check for Updates from the menu bar or **Settings -> About**. BrowserIsolator uses Sparkle to check GitHub Releases for new app versions. Homebrew distribution is intentionally deferred for now to avoid mixing multiple update owners for the same installed app.

### How do I open links from other apps in a specific profile?

Open **Settings -> General -> External Links**, choose the profile under Open in, then click Set as Default Browser. After that, http/https links opened from mail, chat apps, notes, and other apps are routed to the selected profile.

If the browser profile is not ready yet, or if no usable profile exists, BrowserIsolator shows a prompt instead of silently dropping the link and lets you copy the URL. When no profile is available, it can also open the main panel.

### How many profiles can run at once?

There is no hard limit. Running no more than five at once is recommended, depending on memory, CPU, and the pages open in each profile.

## Local CLI and AI Agents

Version 2.1.0 adds the native `isolator` CLI and local MCP (older 2.0.0 packages do not include them; new artifacts depend on the tag build). Open **Settings → Advanced → Automation** to check the local connection, copy the CLI path or MCP configuration, and view the connection guide. Use `isolator profile list` and `isolator page list --profile p1` to select a profile and page. Structure reading, actions, dynamic observation, full DOM/AX exports and screenshots are described in the [automation guide](handbook/14-automation.md).

Screenshots return file paths by default. Interpreting images requires both a vision-capable model and an image-capable tool chain. Enable `--vision` only when both are supported; use text snapshots if support is unknown or images caused hangs. Existing configuration, ports and direct CDP consumers retain their contracts.
