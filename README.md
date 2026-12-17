# hotd0g FM

A Filza-style file manager for iOS built on the [hotd0g](https://github.com/lostfnm/hotd0g) sandbox escape.

It runs as a normal sandboxed app and lazily requests sandbox extensions from `siriactionsd` (`com.apple.siri.VoiceShortcuts.xpc`) via the `resolveBookmarkData:` bug, then presents a browsable filesystem UI over the granted paths.

> **Status:** source only — not yet compiled on a Mac. Expect a few fix-ups on first build.
> **Fork origin:** `hotd0g` is GPL-3.0; this project is GPL-3.0 too (see `LICENSE`).

## What it can reach

- `/private/var/mobile/Media` (PhotosFileProvider bookmark traversal)
- `/private/var/mobile/Containers` — other apps' data containers, app groups, bundles (PhotosFileProvider traversal)
- `/private/var/mobile/Library` and the rest of `/private/var/mobile` (LocalStorage `fid=<inode>` via the inode sweep)
- Its own app Documents container directly

Limits inherited from the exploit: no Keychain, TCC-protected data, or live Health data; runs as `mobile`, not root.

## Features

- **Root screen** — device info, XPC connection status, quick locations, live exploit log.
- **Browser** — list folders/files with icons, kind, size, symlink target; hidden-file toggle; search/filter; sort by name/size/date asc/desc; breadcrumb path footer; grant route + token class in the section header.
- **Navigation** — push into folders, back/up, "Go to Path…" for any path (e.g. `/private/var/mobile/Library/Preferences`).
- **File operations** — New Folder, New File, Rename, Delete (swipe/context menu/multi-select), Copy to…, Move to… with a folder picker. Multi-select mode with bottom action bar.
- **Viewer/editor** — UTF-8 text editor with Save, image preview, hex dump, file + sandbox-extension info, copy path, Share/Export (copies to app tmp then opens the share sheet).
- **Info sheet** — per-entry size, kind, mode, UID/GID, mtime, readability/writability.

## How the exploit is wired

`hotd0gFM/Exploit/` contains the unmodified upstream shim (`Hotd0gShim.h/.m`) plus `Hotd0gFMShim.h/.m`, which adds POSIX write/mkdir/delete/rename/copy/move/info wrappers with errno reporting.

`FileSystem.swift` routes every path through a single serial queue:

1. If the path is already accessible, nothing to do.
2. Under `Media` or `Containers/...` → `hd_photos_grant(path)` (forged `PhotosFileProvider` identifier with relative traversal; consumes the returned scope token).
3. Under the rest of `/private/var/...` → `hd_fid_grant(path)` (`LocalStorage` provider, `fid=<inode>`; first call triggers the inode sweep in `Hotd0gShim`, up to ~10 s).
4. After the scope is consumed, ordinary POSIX calls work on the granted subtree, so the UI's read/write helpers just call them.

The first time you open a Library path, the app may appear to hang for ~10 seconds while `hd_inode_sweep` builds the inode map. Subsequent accesses are fast.

## Build

Requirements: macOS with Xcode 16+ (project uses filesystem-synchronized groups), an iPhone/iPad on iOS 16.0+, and a signing team.

1. Open `hotd0gFM.xcodeproj` in Xcode.
2. Select the `hotd0gFM` target → Signing & Capabilities → pick your team and change the bundle identifier from `com.example.hotd0gfm` if needed.
3. Connect the device, select it, Run.
4. Trust the developer profile on the device the first time.

CLI build after setting `DEVELOPMENT_TEAM`:

```sh
xcodebuild -project hotd0gFM.xcodeproj -scheme hotd0gFM \
  -destination 'generic/platform=iOS' \
  DEVELOPMENT_TEAM=YOURTEAMID CODE_SIGN_STYLE=Automatic build
```

All Swift/ObjC files under `hotd0gFM/` are auto-included by the project; `Info.plist` is excluded from resources via the synchronized-group exception.

## Files

```
hotd0gFM/
  Hotd0gFMApp.swift          app entry, starts shim logger
  ContentView.swift          RootView: device info, connection, quick locations
  BrowserView.swift          BrowserViewModel + folder browser
  DirectoryPickerView.swift  destination picker for Copy/Move
  FileViewerView.swift       text editor / image / hex / info viewer
  SupportViews.swift         LogStore, LogView, ShareSheet, EntryRow, EntryInfoView
  Models.swift               FileEntry, GrantInfo, results, sort options
  FileSystem.swift           serial IO queue, grant routing, async filesystem ops
  Bridging-Header.h          imports both ObjC shims
  Info.plist
  Exploit/
    Hotd0gShim.h/.m          upstream hotd0g PoC shim (unmodified)
    Hotd0gFMShim.h/.m        write/mutate primitives
vendor/hotd0g-poc/           upstream README, LICENSE, original PoC sources for reference
```

## Caveats

- Only test on a device you own. Write operations are real; deletion is recursive.
- No user confirmation beyond the delete dialog; the app does not validate path traversal out of the granted roots, so typing a path elsewhere in "Go to Path…" just fails to grant.
- upstream shim doesn't release consumed sandbox extension handles (intentional for the PoC); they live until app exit.
- If Apple has patched the bug on your iOS build, the grant routes return errors and the browser shows "Could not list …" / permission denied; the direct app Documents location still works.
