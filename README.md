# CopyLune

**English** | [简体中文](README-zh.md)

A lightweight, open-source clipboard history app for macOS that keeps all data on your Mac.

> The current minimum requirement is macOS 15.6. The app does not upload clipboard contents or require Accessibility permission.

## Installation

1. Open the project's [Releases page](../../releases/latest).
2. Download the latest `CopyLune-*.dmg` (formerly `ClipboardHistory-*.dmg`).
3. Open the DMG and drag `CopyLune` into Applications.
4. Launch the app. Its icon will appear in the menu bar.

**Upgrading from ClipboardHistory?** Disable launch at login and quit the old app. Install CopyLune manually for this transition. Both versions share history, backups and preferences, so run only one at a time. Once you have checked your history, remove just the old `.app` and re-enable launch at login if needed. Keep shared app data if an uninstaller offers to remove it. Future updates are available under Preferences → About.

Anyone can download and install the app from Releases without a developer account. The DMG is unsigned. The app has only a local ad-hoc signature, with no Developer ID signature or Apple notarization. macOS may block an app downloaded from the Internet. If that happens, first verify the DMG SHA-256 shown on the Release page. If you trust the official build, the [installation guide](docs/INSTALL-GUIDE.txt) explains how to approve this app through Privacy & Security without disabling Gatekeeper. Do not do this for files from an untrusted source.

## Start recording

On first launch, Privacy & Permissions opens. Recording stays off across restarts until you choose **开始记录** (Start Recording). To return later, right-click the menu bar icon and choose **开始记录…** to open Privacy & Permissions. Existing installations continue recording after an upgrade.

Once enabled, recording saves text, rich text, images and file paths on this Mac without additional encryption. Pausing from the menu lasts until you resume or restart. **Preferences → 隐私与权限** shows recording status separately from the system clipboard policy. System Default does not guarantee access. If the policy is Always Deny, search for clipboard access in System Settings to change it.

## Using the panel

- Click the menu bar icon or press `⇧⌘C` to toggle the panel. Drag the search bar to move the panel, or double-click the top edge to center it. Shift-drag to select text in the search field. The history list, App grid, and text and file previews use a slim scrollbar without a track. It fades out after scrolling stops. Move the pointer to the right edge to reveal and drag it.
- Search by content, filename or source app. Choose **App**, search for an app and click its icon or press Enter to browse its records. Use Back or Esc to return to the grid.
- Click to preview, double-click to copy and close, or drag an item out. Right-click to copy, pin, favorite or delete. Click **收藏** in the category row to limit types, source apps and searches to favorites. Click it again to remove that filter, or click **全部** to reset all filters while keeping your query. Reopening the panel resets the filters. Right-click a record to show or hide the preview until the panel closes.
- In **偏好设置 → 通用 → 记录多选** (Preferences → General → Multi-select), independently enable checkboxes on the app icon or right edge, or keyboard and context-menu selection. With the latter enabled, use `⌘`-click to toggle, `Shift`-click to select a range, or right-click and choose 多选. With list focus, `⇧↑` / `⇧↓` extend the selection and `⌘A` selects the current results. Click a row to toggle it or press `Esc` to exit.
- Press `Delete` or use the bottom bar to remove selected records. Pins and favorites require confirmation in multi-select. Within 5 seconds, click Undo or press `⌘Z` to restore the last deletion as a group. Selections over 20 items or 64 MiB require confirmation and cannot be undone. Bulk invalid-file cleanup, automatic cleanup and clearing all history cannot be undone.

| Key | Action |
| --- | --- |
| `↑` / `↓` | Move the selection |
| `Enter` | Copy the selected item and close the panel |
| `Option + Enter` | Temporarily use the other text copy mode |
| `⌘1`–`⌘9` | Select one of the first nine items |
| `Delete` / `Backspace` | Delete the selected item |
| `⌘P` | Pin or unpin the selected item |
| `⇧⌘F` | Favorite or unfavorite the selected item |
| `⌘Z` | Undo deletion |
| `Esc` | Exit multi-select, clear search, return to the App grid if applicable, then close the panel |

## Preferences

Right-click the menu bar icon and choose **偏好设置…** (Preferences). In **通用 → 应用图标** (General → App Icon), choose one of four icons for the context menu and About. Your choice persists across launches. Finder keeps the default blue crescent. The monochrome menu bar icon shows a pause mark when recording is off.

| Page | Controls |
| --- | --- |
| 通用 · General | Launch at login, default copy mode, closing after a drag, glass and previews |
| 快捷键 · Shortcuts | Customize panel, pin, favorite and alternative-copy shortcuts, see key bindings or restore defaults |
| 历史记录 · History | Set retention limits, review backup differences, import records and export a compressed backup |
| 清理 · Cleanup | Check missing files, schedule daily cleanup or clear history and optionally delete backups |
| 文件与图片 · Files & Images | Show image paths, save small file copies, link a screenshot folder and identify screenshot sources |
| 隐私与权限 · Privacy & Permissions | Check recording and system access or ignore apps |
| 关于 · About | View the version and build number, check for updates or open project and support links |

In About, choose **检查更新** (Check for Updates) to check the latest stable GitHub release. Daily checks are off by default. You can set a local time for them. They only notify you. Right-click the menu bar icon when ↑ appears to review the update.

Choose **更新** (Update) to download the DMG. You can follow the progress or cancel. After checking the size and SHA-256, the app asks whether to install and restart. Choose **稍后** (Later) to resume from About before quitting. To skip that prompt for this download only, select **本次下载完成后自动安装并重启应用**. Only CopyLune restarts, briefly interrupting recording. macOS may still ask for confirmation.

If only **手动下载…** (Manual Download) appears, download the DMG from the release page and follow the installation steps above.

### Missing history after switching builds?

Check the running app’s path in About. History shows the estimated size of the current database and backups, their combined total, and any recognized legacy store separately. Database files may shrink later after deletion. You can open the database and backup folders in Finder. Avoid moving or replacing database files while the app is running.

In **Preferences → History → 备份与恢复**, expand **查看自动备份** to see when and why each backup was made, its total record count and an estimate of missing records. Choose **检查…** to review the merge before confirming. At startup, CopyLune may prompt once if history is empty or substantially smaller than a backup. Backups kept after clearing history remain available for manual review.

Uninstallers can remove both history and automatic backups. Before uninstalling or moving to another Mac, choose **导出备份…** and select a safe folder outside the app data directory. The compressed `.copylune` file includes current records, pins, favorites and saved file copies. It has an integrity checksum and **is not encrypted**. Use **导入记录…** to select that file or a complete backup folder containing `default.store`. Only import trusted backups.

The first upgrade to the new storage location automatically migrates recognized history. Running an older build afterward may create a separate database at the original location. Only then will **旧版剪贴板记录** appear in History. Quit the older build and click **检查旧版记录…**. Import skips matching content or IDs and leaves the old store intact. If the combined count exceeds your limit, choose a larger preset and confirm the lasting change. Imports above 5,000 ordinary items stop without truncation. Resolve age conflicts or more than three pins before retrying. Pins and favorites do not count toward the limit. Even with age expiry disabled, exceeding the count limit removes the oldest ordinary items.

### Can I copy an item after the original moves?

Image records contain the image itself, so you can still copy or drag them out. Very large screenshots are compressed. If your capture tool both saves and copies images, you can link its folder under **文件与图片 → 高级截图选项**. New images are linked only when their contents uniquely match a recent file at the top level of that folder. Screenshot source inference only affects app grouping.

Other files are stored as paths by default. Turn on **复制小文件时保存副本** to save unencrypted copies of eligible local files among the first 32 items, up to 5 MiB per capture. Multi-file copies skip unavailable items. If none are available, the current clipboard stays intact.

### Cleaning up missing files

Click a missing file record to review it and remove just that item. Esc cancels the prompt. Arrow-key navigation does not trigger it. Use **清理** to recheck the entire history and confirm a batch. Only ordinary file records with all originals confirmed missing and no stored copies qualify. Cleanup skips images, partly available groups, pins, favorites and uncertain cases such as offline volumes or insufficient permissions. It rechecks before removal and leaves original files and the current clipboard untouched.

Automatic cleanup is off by default. Choose 1, 7, 30 or 90 days and a daily check time (09:00 by default). The clock starts when loss is first confirmed and resets if a check finds the file restored or its status uncertain. No checks run while the app is closed. Launching or waking catches up at most once. History count and age limits apply independently and can remove ordinary records sooner.

**Clear All History** also removes pins and favorites. If database backups exist, you can choose to delete them in the confirmation dialog.

## Privacy

- All history data is stored locally with SwiftData.
- The app has no accounts, cloud sync, analytics SDKs, or network upload features.
- Clipboard contents marked confidential, transient, or auto-generated are skipped automatically; content from Apple Passwords and other known password managers is not recorded by default.
- You can clear all history (optionally together with database backups) or ignore specific apps in Preferences.
- Pinned and favorite items are excluded from automatic cleanup, but can still be deleted manually.
- Schema upgrades and database recovery keep up to 5 local backups that may contain old history content; they stay on this Mac.

See [PRIVACY.md](PRIVACY.md) for complete details.

## Building from source

You need macOS and Xcode 26 or later.

1. Open `CopyLune.xcodeproj` in Xcode.
2. Wait for Swift Package Manager to fetch `KeyboardShortcuts` 3.0.1.
3. Select the `CopyLune` scheme and `My Mac`.
4. Click Run.

To build from the command line:

```bash
xcodebuild \
  -project CopyLune.xcodeproj \
  -scheme CopyLune \
  -configuration Debug \
  -destination 'platform=macOS' \
  CODE_SIGNING_ALLOWED=NO \
  build
```

Run `swift test` from the project root for the XCTest suite, including temporary database migration and offscreen panel tests. No local Xcode test target is required. Run `./Tests/run_logic_tests.sh` for the smaller standalone logic checks. Use the Xcode project for building the app bundle.

## Packaging a DMG

Default builds use `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` from the Xcode app target. Update checks read the built app’s version. To override both values for testing or release, set `VERSION` and `BUILD_NUMBER` before running the commands below. Install `dmgkit` separately and verify the bundle before packaging.

```bash
set -e
: "${VERSION:?}" "${BUILD_NUMBER:?}"
xcodebuild -project CopyLune.xcodeproj \
  -scheme CopyLune \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -derivedDataPath build/ReleaseDerivedData \
  MARKETING_VERSION="$VERSION" \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  CODE_SIGNING_ALLOWED=NO \
  build
APP="build/ReleaseDerivedData/Build/Products/Release/CopyLune.app"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")" = "$VERSION"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")" = "$BUILD_NUMBER"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
make-dmg "$APP" -v "$VERSION" -o dist --guide docs/INSTALL-GUIDE.txt
```

Public releases require no paid developer account. The build disables Xcode signing, then applies a local ad-hoc signature to the app for Apple silicon compatibility. `make-dmg` creates and verifies the DMG without signing or notarizing it.

## License

This project is available under the [MIT License](LICENSE). The `KeyboardShortcuts` dependency is also licensed under the MIT License.
