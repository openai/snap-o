---
layout: guide
title: "Screen capture · Snap-O"
description: Use Live Preview, annotate screenshots, crop captures, and trim recordings in Snap-O.
styles:
- guide.css
- network-inspector.css
- screen-capture.css
languages:
- bash
breadcrumbs:
- label: Snap-O
  href: index.html
setup: capture
guide_links:
- label: Take a screenshot
  section: take-a-screenshot
- label: Record the screen
  section: record-the-screen
---

# Screen capture

Grab a screenshot or record a quick walkthrough. You don’t need to change your Android app.
{.lead}

## Take a screenshot

1. Connect your phone with USB debugging on, or [start an emulator](#device-manager).
2. Open Snap-O and select your device. Once you see it in Live Preview, press `⇧⌘S`.
3. Press `D` to draw or `H` to highlight. Click the checkmark and choose **Save** to keep it in Snap-O, or press `⌘S` to save a file.

Just need a quick screenshot? Hold Command and drag the image from Live Preview into another app. You’ll also find a copy in [Capture History](#capture-history).
{.notice}

Save your screenshot before starting another capture. To [record the screen](#record-the-screen), press `⇧⌘V` to start and again to stop.

<details id="platform-tools" markdown="1">
<summary>Device missing from the list?</summary>

If you use Android Studio, you probably have Android SDK Platform-Tools already. Check whether `adb devices` lists your phone or emulator. If it says **unauthorized**, unlock your phone and accept the USB debugging prompt.

If your shell can’t find `adb`, check the `platform-tools` folder in your Android SDK. You can install missing tools in Android Studio’s **SDK Manager → SDK Tools** or run `brew install android-platform-tools`.

</details>

## Live Preview

Snap-O opens in Live Preview by default. Click and drag within the preview to interact with the device. Use `⌘[` and `⌘]` to switch between connected devices.

Click the device name in the Capture title bar to open the picker. If no device is connected, click **Devices**. Select a device to preview it. The picker shows a live thumbnail for the selected device and cached screenshots for the others. Devices stay in the same order when you switch between them.

You can preview the same device in multiple Snap-O windows. Each window keeps its own selection.

When Snap-O opens in Live Preview mode, it starts connecting as soon as it finds the selected phone. If macOS is sharing the Snap-O window, the preview stays live when another window covers it.

An unshared preview pauses after its window has been fully covered for about three seconds. When you return, Snap-O blurs the last frame, if one is available, until a fresh frame arrives.

Drag the top or bottom edge of the Capture window to adjust its height. Double-click any edge to fit the window to the available space. Use the macOS **Fill** command to expand the window across the desktop. In Fill, full screen, and Split View, the preview stays centered and keeps its aspect ratio.

You can open an emulator preview while Android is still booting. The emulator screen can appear before Android is ready for input. Snap-O retries display discovery and emulator control discovery automatically. Rotation and supported display or posture controls become available without reopening the preview.

Hold Option and drag to use two touch points for pinch or rotation gestures. Hold Option-Shift while dragging to move both points together. The touch markers show where the gesture will act.

Right-click the preview for **Copy Image** or **Save Image As…**. Both actions add the frame to Capture History. Watching the preview alone does not.

With keyboard focus outside the device image, press `Esc` to stop the preview, or `⇧⌘L` to start it again. Choose **Device → Start With** to change how new windows open.

## Device and emulator controls

Live Preview shows floating controls beside the Capture window. Use **Back**, **Home**, **Recents**, **Volume Down**, **Volume Up**, and **Power/Wake** to control the selected device. Hold a control to send a long press. For example, hold **Power/Wake** to open the power menu on devices configured for it.

Physical devices and emulators offer **Rotate Left** and **Rotate Right**. Emulator rotation changes the virtual device’s orientation through its sensors. Physical-device rotation temporarily locks the orientation; Snap-O restores the original rotation mode when live preview ends. Apps that require a fixed orientation may stay in that orientation. Supported emulators show **Display Mode** and **Posture** menus. Available choices depend on the emulator. Display and posture controls can remain unavailable during boot; Snap-O retries automatically.

Right-click the controls and choose **Position → Left of Window** or **Position → Below Capture Pane**. Snap-O remembers this position. The controls stay anchored outside the window, even when that places them offscreen. They hide when Snap-O becomes inactive.

## Keyboard input

Click the device image to type, delete text, or use arrow keys. **Keyboard input** is on by default; toggle it in the floating controls. Click outside the image to release keyboard focus.

While the device image has keyboard focus, `⌘C` copies selected Android text and `⌘V` pastes Mac text into Android. These actions also work with clipboard sync off. Use Paste for characters the Android keyboard cannot type, including emoji. To copy the preview image, use its **Copy Image** context menu.

`Esc` goes to Android while the image has keyboard focus, unless it cancels an active gesture or text composition.

## Clipboard sync

The **Sync clipboard** button in the floating controls toggles text sync between Mac and Android. This is a global setting, shared by every Capture window. It is on by default, and Snap-O remembers your choice after restarting.

Only the focused Capture window in Live Preview can sync its selected device. Visible background windows do not sync. Sync stops when the window loses focus, Snap-O becomes inactive, the preview closes, or the toggle is turned off. Focusing another Live Preview window switches sync to that window's device.

When sync starts, supported text already on the Mac takes priority. Android text fills an empty Mac clipboard. Images, files, empty text, and text larger than 1 MiB are not synced. Existing Mac clipboard items are preserved when sync starts, even if they cannot be synced. A newer Mac copy takes priority over an incoming Android update.

If the clipboard connection is unavailable, Snap-O retries. Hover over the clipboard button to check its status.

## Send files and install APKs

Drop regular files from Finder onto Live Preview to copy them into the selected device's **Downloads** folder. Folders and symbolic links are not supported. If a filename already exists, choose **Keep Both**, **Replace**, or **Skip**.

Dropping APK files opens a prompt. Choose **Install** to install them, **Copy to Downloads** to copy them without installing, or **Cancel**. When a drop contains APKs and other files, **Install** installs the APKs and copies the remaining files to Downloads.

Progress and transfer errors appear at the bottom of the preview. Device policy can block transfers. Closing the preview cancels the remaining work.

## Device Manager {#device-manager}

Device Manager lists connected devices and local Android virtual devices (AVDs). Choose **Device → Device Manager** or click **Device Manager…** at the bottom of the device picker. Device Manager first shipped in [Snap-O 11.0.0](https://github.com/openai/snap-o/releases/tag/11.0.0).

### Create an emulator

Install **Android Emulator** and **Android SDK Command-line Tools (latest)** from Android Studio’s SDK Manager. Snap-O looks for the SDK in `ANDROID_HOME`, `ANDROID_SDK_ROOT`, then `~/Library/Android/sdk`. The SDK tools need JDK 17 or newer. Snap-O can use Android Studio’s bundled JDK when `JAVA_HOME` is unset.

Click **+** in Device Manager and follow the three steps. Use the back arrow beside the title to revisit a choice. Drag the edge of the sheet to see more rows.

1. **Choose a System Image**. Select a device type, such as **Phone & tablet** or **Wear OS**. Filter by API and variant with terms like `36 play` or `16kb`. For an image under **Available to download**, click the arrow beside its version and review any SDK license prompt. The row shows progress and moves to **Installed** when ready. Click **Continue**.
2. **Choose a Hardware Profile**. Compare screen size, resolution, and density. Filter by model or display specs, select a profile, and click **Continue**.
3. **Configure Emulator**. Start typing to replace the suggested name. Adjust the settings, then click **Create**. The stopped emulator appears in Device Manager.

If an image needs another SDK package or uses a custom download source, Snap-O asks you to review the packages and their sources before installation. An Android Emulator update applies to every virtual device in that SDK.

Leave **RAM**, **CPU cores**, or **Internal storage** blank to use the displayed default. Hover over a field to see its default after you enter a value. Internal storage is the space Android can use for apps and their data. Set its size before the first boot.

With **Graphics** set to **Automatic**, the emulator chooses a renderer for your Mac and system image. Under **Startup**, **Quick Boot** resumes a saved session when available. **Cold Boot** starts Android from power-off each time and keeps your apps and data.

For each camera the profile supports, choose **None**, **Emulated** for a test pattern, or a webcam. The back camera also offers **Virtual scene**, a simulated room. Android Emulator saves the webcam number. Connecting or disconnecting a camera can change which device has that number. Assign each webcam to one side at a time. Enable **Hardware keyboard** to use your Mac keyboard.

### Edit an emulator

Choose **Edit…** from the emulator’s actions menu. You can change settings while it runs. Click **Stop** in the editor when you’re ready to shut down Android. The editor keeps your changes and enables **Save** once the emulator stops. You can also stop it from Android Studio.

**Emulator name** sets the display name. Device links use the AVD name assigned at creation. Clear a custom RAM or core count to restore its default. The first boot sets the size of the data disk. Hover over the lock beside its capacity for details. Create another emulator to use a different size.

Click **Change…** beside the hardware profile to see profiles compatible with the installed image. Select a profile and click **Use Profile** to review its display and defaults. **Save** applies your edits together. The emulator keeps its apps and data and cold boots with the new profile on its next start.

Some displays, such as the Pixel Fold’s cover display, need a different layout on disk. In that case, **Create New…** opens settings for a second emulator with the selected profile and installed image. Your apps and data stay on the original device. To choose a different image, start with **+** in Device Manager.

### Start and stop an emulator

Click **Start** beside a stopped emulator. The row shows startup progress until Android finishes booting. Click **Open** to select a running emulator or connected phone in Live Preview and focus Capture. Start and Cold Boot do not select a device or focus Capture. Double-clicking a thumbnail also opens a running device or starts a stopped emulator.

Use **Stop** to shut down an emulator, or **Cold Boot** in its actions menu to start without loading a saved snapshot. **Reveal in Finder** opens its files. **Delete** asks for confirmation before moving a stopped emulator and its data to Trash. Connected phones have no emulator lifecycle controls.

If a Pixel Fold’s cover display stays blank in Live Preview after Quick Boot, choose **Cold Boot**. This can happen when you stop the emulator while Android is setting up the cover display.

If two devices on the same ADB server share a serial, Snap-O lists the serial in **ADB Servers** and skips both devices. Disconnect one to use the other. Devices with unique serials stay available.

When the local ADB server is missing, Snap-O starts it using your Android SDK. Existing ADB connections, including remote tunnels, are left in place. If startup fails, the Capture pane shows the error and a **Start ADB server** button.

Quitting Snap-O leaves running emulators available to other tools.

### Open a device from a link

Device links bring Capture to the front. If no Capture window is open, Snap-O opens one. Use `snapo://open` to show the current device’s Live Preview. To select a connected device, include its ADB serial.

```bash
open 'snapo://open?serial=emulator-5554'
```

You can also open an emulator by its AVD name. Add `start=true` to start it if it is stopped:

```bash
open 'snapo://open?avd=Pixel_8&start=true'
```

Use either `serial` or `avd`, and percent-encode spaces or other special characters in its value.

While a link opens, Snap-O pauses the previous preview and disables screenshots and recordings. If the device is unavailable, choose **Retry** to try again, **Cancel** to return to the previous device, or select another device from the picker.

<details markdown="1" id="remote-adb">
<summary>ADB servers</summary>

If you have an ADB server on another computer accessible via SSH, you can connect to it with Snap-O. Open **Device → ADB Servers…** and click **Add Server**.

Set up SSH access in your Terminal first. Snap-O cannot display SSH login or host-key prompts. The SSH server must allow port forwarding. The ADB server must already be running on the remote computer’s loopback address (`127.0.0.1`, port `5037` by default).

To open a device on an already-connected SSH server, use its saved SSH destination:

```bash
open 'snapo://open?serial=emulator-5554&server=devbox&port=2222&adb_port=5038'
```

`server` matches the saved destination exactly, including an SSH config alias or `user@host`. `port` matches the saved SSH port override; omit it when no override is configured. If omitted, the destination and ADB port must identify one enabled server. `adb_port` defaults to `5037`.

Omit `server` or use `server=localhost` for the local ADB server. These connection parameters apply only to `serial` links; `port` applies only to SSH servers.

For a saved but disabled SSH server, Snap-O asks you to enable it and open the requested device. Cancel leaves the server disabled. Links wait for connection and device discovery after approval.

For an unknown SSH server, Snap-O first warns that an external link requested a new server. **Review Server** opens a prefilled **Add ADB Server** dialog without connecting. Review or edit the connection, then choose **Add and Open** to save it, connect, and open the requested device. Cancel at either step discards the request.

Incoming confirmations do not accept Enter as approval. Additional device links are ignored while a request is being reviewed or saved. Once approved, the request stays bound to that server and reports connection or device discovery errors.

</details>

## Record the screen

Press `⇧⌘V` to start recording the device shown in the window. Press it again to stop. Live Preview stays interactive during regular recordings, so you can continue using the device. When **Record Screen as Bug Report** is enabled, the window shows the device name and recording status while Live Preview is paused.

The finished recording opens for review. Press Space to pause or resume playback, use the timeline to scrub, or change the playback speed. Left and Right Arrow step through frames to inspect an animation or transition.

The window stays on the recording device until you stop. To capture another device at the same time, open another window and select that device.

Click the audio button beside Record to choose what goes into the video. **Record Device Audio** is on by default and captures sounds played by Android. Under **Microphone**, choose **Off**, **Device**, or **Computer**. Snap-O remembers both settings. The toolbar shows a speaker, a microphone, or both. A crossed-out speaker means audio is off.

Choose **Computer** when the app you are testing needs the Android microphone. Snap-O records your computer’s default sound input directly. The first time you record, macOS asks for microphone access. Leave **Record Device Audio** on to include Android playback alongside your voice.

Device audio and the device microphone require Android 13 or newer, starting with [Snap-O 15.0.0](https://github.com/openai/snap-o/releases/tag/15.0.0). The computer microphone works on older Android devices starting with [Snap-O 15.1.0](https://github.com/openai/snap-o/releases/tag/15.1.0). Bug-report recordings capture video only. The device keeps playing sound. Apps can exclude their playback from capture.

**Device** records the microphone Android receives. A voice app can reserve that input, leaving your voice out of the recording. If Android reports that it silenced Snap-O’s microphone, a warning appears in review. Android can also report an active microphone that delivers little or no sound.

On an emulator, **Device** records the virtual microphone. To feed the computer microphone to the emulator itself, enable **Extended Controls → Microphone → Enable Host Microphone Access**. See [Android Emulator microphone controls](https://developer.android.com/studio/run/emulator-extended-controls).

## Edit a capture {#review-and-crop}

New screenshots and recordings stay in review until you save or discard them. Click the device name in the title bar to choose another device during review. You can also use `⌘[` or `⌘]`. Snap-O asks before discarding your capture. Choose **Keep Editing** to cancel or **Discard and Switch** to open the selected device.

Drag an edge or corner of the crop boundary to resize it. Once cropped, drag inside the boundary to move the crop.

For a screenshot, select **Pen** (`D`) to draw an outline or **Highlighter** (`H`) to mark text. Press and hold either tool to choose its color. Each tool shows the color it remembers. Select **Pointer** (`V`) or press `Esc` to return to cropping and dragging. From Pointer, `⇧D` selects Highlighter. Press `⇧D` again to switch between Pen and Highlighter.

In a narrow pane, click the active tool to open the tool menu. Click a tool’s name to select it, or click the color beside **Pen** or **Highlighter**. Choosing a color also selects the tool. If **Undo** and **Redo** don’t fit in the toolbar, they appear at the bottom of the menu.

Use **Undo** (`⌘Z`) and **Redo** (`⇧⌘Z`) for screenshot edits. Each stroke is one step. Consecutive crop adjustments count as one step. Moving the crop keeps strokes aligned with the original image.

For recordings with audio, hover over the speaker in the playback controls to adjust the volume. Click the speaker to mute or unmute playback.

For a recording, click the scissors to trim it. Drag the timeline handles or edit **Start** and **End**, then click **Apply Trim**. Press `Esc` to cancel the trim edit. Saved and shared copies use the selected crop. Snap-O removes video frames and audio outside the selected time range when you copy, save, drag, or add the trimmed MP4 to Capture History.

Click the checkmark to save the edited capture to Capture History. Enter an optional name, then click **Save**. Click the cross (**Discard**) to remove the unsaved capture and return to Live Preview.

During a stroke, crop drag, or trim edit, `Esc` cancels that edit. With drawing tools off and no edit in progress, `Esc` opens a discard confirmation. Press `Enter` to discard or `Esc` to keep editing.

When you take a screenshot or start a recording, Snap-O asks before replacing an edited screenshot or an unsaved recording. Choose **Keep Editing** to cancel. You can replace an unedited screenshot without a prompt.

Returning to Live Preview with `⇧⌘L`, closing the window, or quitting discards unsaved captures without a prompt. Save them to Capture History first if you want to keep them.

## Drag & drop, and sharing {#drag-and-drop}

In review, click **Copy Image** or **Copy Recording** next to the save checkmark, or press `⌘C`. The Copy icon briefly changes to a page with a checkmark.

Screenshots include your crop and annotations. Recordings paste as MP4 files with your crop and applied trim. You can close the preview before pasting into an app that accepts video files.

Drag a screenshot or recording into any app that accepts images or video. If you’ve cropped the capture or have a drawing tool selected, hold Command and drag from inside the crop. Dragging or saving a screenshot also includes your annotations. Click the save checkmark to keep a copy in Capture History.

Snap-O moves its window behind other apps during the drag so you can reach the drop target. It restores the previous window order when you drop the file or cancel.

Dragging a saved capture from Capture History leaves the original in place. Saved and dragged files use the capture name when you’ve assigned one.

Right-click a screenshot or recording in review or Capture History to choose an action.

- **Copy** (`⌘C`) copies the image or MP4 file to the clipboard.
- **Save As…** (`⌘S`) exports a file without creating a History entry. You keep the file if you discard the review or delete the History entry.
- **Show in Finder** (`⌘R`) selects the original file if the capture is in History. For an unsaved capture, Snap-O exports a temporary copy with your edits and keeps the preview open.

You can also choose **File → Show in Finder**. Snap-O clears temporary copies the next time it starts.

## Capture History {#capture-history}

Capture History keeps the screenshots and recordings you save from review, along with frames shared from Live Preview. They remain on your Mac after you close their windows or restart Snap-O, so you can revisit them without the original device connected.

Open **Window → Capture History** (`⌘Y`) to browse captures by day, newest first.

Double-click an entry to preview it. Press Left or Right Arrow, or click the arrows at the sides of the preview, to browse captures in grid order. Click a recording to use the arrow keys to step one frame at a time. Click the space beside the recording to browse captures with the keyboard again. Press `Esc` to return to the grid.

Each new capture creates one entry. Older entries can contain multiple captures. In a grouped entry, you can also use the toolbar thumbnails or `⌘[` and `⌘]` to switch devices.

Captures saved without a name appear as **Untitled**. Click the name in the history preview to rename it, or choose **Rename** from the history grid's context menu. The name applies to all captures in the entry.

Click an entry to select it. Command-click toggles individual entries; Shift-click selects a range. Drag from empty grid space, including padding inside an entry, to select entries with a rectangle. Hold Command or Shift while dragging to add to the selection. Drag a media thumbnail to export it; text and padding do not start exports. Press Delete or `⌘Delete`, or right-click a selected entry and choose **Delete…**, to delete the selection. The confirmation counts the screenshots and recordings inside the selected entries.

<details markdown="1" id="manage-history-storage">
<summary>Manage history storage</summary>

History keeps captures for 30 days by default, with a 5 GB storage limit. Open **History Storage** in the history window's toolbar to see disk usage and change these limits. If you have not chosen a retention period, it follows the current app default.

Snap-O removes the oldest captures when either limit is reached. All devices in an entry are removed together. Captures that are recording or in use are kept. The newest capture is kept for 24 hours if it exceeds the storage limit, so usage can temporarily exceed the limit.

To remove a group, open it and choose **Delete Capture**. **Clear History…** removes all entries that are no longer recording or in use. Close other viewers first if a capture cannot be deleted. Snap-O asks for confirmation before applying storage settings that remove older captures.

</details>

## Keyboard shortcuts

| Action                    | Shortcut |
|---------------------------|----------|
| New screenshot            | `⇧⌘S`    |
| Start / stop recording    | `⇧⌘V`    |
| Start live preview        | `⇧⌘L`    |
| Leave capture review      | `Esc`    |
| Open Capture History      | `⌘Y`     |
| Open Device Manager       | `⇧⌘M`    |
| Copy capture              | `⌘C`     |
| Save capture as           | `⌘S`     |
| Show capture in Finder    | `⌘R`     |
| Undo screenshot edit      | `⌘Z`     |
| Redo screenshot edit      | `⇧⌘Z`    |
| Previous device           | `⌘[`     |
| Next device               | `⌘]`     |
| Show / hide Capture       | `⌥⌘C`    |

These device shortcuts act on the selected device while Live Preview is visible.
They also work when the control bar is hidden.

| Device action             | Shortcut |
|---------------------------|----------|
| Back                      | `⇧⌘B`    |
| Home                      | `⇧⌘H`    |
| Recent apps               | `⇧⌘W`    |
| Power / wake              | `⇧⌘P`    |
| Volume up                 | `⇧⌘U`    |
| Volume down               | `⇧⌘D`    |
| Rotate device left        | `⌘L`     |
| Rotate device right       | `⌘R`     |
