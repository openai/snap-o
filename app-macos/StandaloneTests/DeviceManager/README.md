# Device Manager checks

Run `bash app-macos/StandaloneTests/DeviceManager/test.sh` from the repository root.
Each test checks one behavior. The suite covers connected-first ordering,
duplicate emulator rows, safe deletion, stale locks, console authentication,
wrong-emulator shutdown, and console deadlines. A temporary SDK also exercises
AVD creation, profile defaults, config edits, and image installation with license prompts.
Fixtures never touch installed AVDs.
Native ADB transport reuse and timeout tests live in
`Snap-OIntegrationTests/Device/ADBDiscoveryTimeoutTests.swift`.

When `ANDROID_HOME` or `ANDROID_SDK_ROOT` contains `cmdline-tools/latest`,
the suite also tests the installed SDK library with a local update site.
Use JDK 17 or newer. To check a specific version, run
`python3 app-macos/StandaloneTests/DeviceManager/system-image-packages.py /path/to/cmdline-tools/20.0`.

## Signed app smoke test

Build the Release app and bundled service with an Apple Development identity:

```sh
DEVICE_MANAGER_SIGNING_IDENTITY='Apple Development: Your Name (CERTIFICATE_ID)' \
  bash app-macos/StandaloneTests/DeviceManager/build-sandbox-app.sh /tmp/snapo-device-manager
open /tmp/snapo-device-manager/Snap-O.app
```

Use an identity reported by `security find-identity -v -p codesigning`.
The script verifies signatures, sandbox entitlements, and the bundled service identity.
It uses a separate app identifier, `com.openai.snapo.device-manager-test`.
It runs no emulator commands and changes no AVDs. Quit this test app before rebuilding.
Set `SNAPO_TEST_DERIVED_DATA` to reuse an existing build cache.
The script defaults to Release. Use `SNAPO_TEST_CONFIGURATION=Debug` for a Debug
build, with a separate output directory.

The following checks exercise the production service through the normal UI:

1. Open the test app. Confirm the capture title's ellipsis opens Device Manager.
2. Confirm configured AVDs appear without a separate helper installation.
3. Open Device → Device Manager. Start an existing AVD. Confirm the row shows
   startup progress (Starting, Connecting, Booting). Confirm Open becomes available
   during boot once the emulator is discovered, and double-click opens the same preview.
   Confirm Start preserves the current Capture selection and window focus.
   Click Open and confirm Capture selects that emulator in Live Preview and gains focus.
4. Stop it, then cold boot it. Also cold boot a running emulator. Confirm Cold Boot
   shows startup progress without selecting the emulator or focusing Capture.
5. Check that rows show screenshots, or mirrored frames from active Live Preview.
   Double-click a thumbnail: running devices should open; stopped emulators should start.
   Stop a disposable AVD and check Delete confirmation and moving its files to Trash.
6. Start an emulator outside Snap-O. Confirm the window observes it.
7. Connect a physical device. Confirm it appears above offline emulators, Open
   selects it in Live Preview, and unplugging it removes its row. Physical devices
   must have no emulator lifecycle controls.
8. Quit Snap-O. Confirm its AndroidHostService process exits. Running emulators
   should remain available to other tools.

### Create and edit an emulator

Use a disposable SDK and AVD directory for this check. Install Android Emulator
and Android SDK Command-line Tools in the test SDK.

1. Click **+**. Check the sheet size while images load. Resize the sheet and
   check that the list grows. Switch device types and check the available
   releases. Select an image under **Installed**. Check that **Continue** is enabled.
2. Filter by version and distribution. Select an image under **Available to download**
   and check that **Continue** is disabled. Click the download arrow beside the version.
   For an image that needs an emulator update, check the source and both versions.
   Cancel, verify the installed version, then retry and approve the update.
   If a license appears, decline and check that the image still requires a download.
   Retry with an approved license. Check progress on the row. The selected image
   should move to **Installed** and enable **Continue**.
3. Filter for a different installed image and press Return. Check the image and device
   type above the profile list. Check the screen specs, filter for a different profile
   by name or resolution, and press Return. Check the profile in the settings header.
4. Check that typing replaces the entire suggested name. Enter custom RAM and core
   counts, then hover to check their defaults. Use the back arrow twice and check both
   filters and selections. Continue with another profile. Check that the custom name
   is selected and the overrides are intact. Change the name and RAM again, then
   press Return. Check that the new AVD appears as stopped with the latest name.
5. Edit the new phone before its first boot. Check the saved RAM. Set **Internal storage** to 8 GB,
   **Front camera** to **Emulated**, and **Back camera** to **Virtual scene**.
   Press Return to save and reopen to verify the values.
6. Start the phone and check both sources in the camera app through Live Preview.
   Choose **Edit…** while the phone is running. Hover over the lock beside 8 GB
   and check that it explains when the size becomes fixed. Change the name and
   check that **Save** is disabled. Write a test file, then click **Stop** in
   the editor. Check for progress during shutdown, then an enabled **Save**
   with the draft name still present. Save and reopen to check the name.
7. Start again and open **Edit…**. Change the name and stop the emulator from
   another app. Check that **Save** becomes available. Click **Change…** beside
   the profile, filter by resolution, cancel the picker, and check the draft.
8. Choose a compatible profile and click **Use Profile**. Clear a resource override,
   save, and reopen to check the new default. Start the emulator. Check its new
   display and read the saved file. Stop it to save a Quick Boot snapshot.
9. Set **Startup** to **Cold Boot**. Start, change the test file, and stop. Switch
   back to **Quick Boot**. Start twice, stopping between sessions, and check that
   both sessions show the updated file.
10. For a stopped phone that has booted, select Pixel Fold. Check that **Create New…**
    opens settings for the foldable with the same image. Use the back arrow to verify
    the previous selection and draft. Create the foldable and check its cover
    display. Delete the disposable AVDs.

### Host service

All builds restrict the service to the same user. Debug and Local builds skip
signing checks and launch constraints, so developers can use ad-hoc signing.
Release builds also require the expected app signing identifier and the helper's
Apple developer team. The service reads this identity from its own signature,
never from the containing app. A responsible-process launch constraint also
prevents another app from launching an extracted Release helper.

Creation accepts a hardware profile and a compatible image from the SDK.
The editor can read any registered AVD with a valid configuration. Saving requires
a stopped AVD, its original configuration revision and an exclusive lock.
ADB startup accepts only settings for finding adb and uses fixed command arguments.
It has no login item, daemon, or public listening port.
The app uses its native ADB client for device discovery, boot checks, and Live Preview.
The helper talks directly to emulator consoles for AVD identity and shutdown. It reads
`~/.emulator_console_auth_token` and verifies the AVD path on the same connection
before sending `kill`. It does not expose the token to the app.
Device tracking requests ADB startup once per outage. The helper starts ADB only
when connecting to `127.0.0.1:5037` is refused. A listening endpoint, including a
tunnel, is left alone. Timeouts and other probe errors do not trigger startup.
The helper checks again before launching, uses a five-second command timeout,
and verifies that a listener appeared. It never sends `kill-server`.
A successful device list, including an empty list, rearms recovery for the next
outage. If startup fails, the capture window shows the error and a **Start ADB server**
button. The button uses the same guarded startup policy. Starting ADB in Terminal
also lets Snap-O reconnect automatically.
ADB startup is independent of the Emulator package and AVD inventory.
The helper also uses SDK adb commands to read emulator display configuration.

### XPC security checks

The Device Manager suite always runs the unsigned policy checks. With
`SNAPO_DERIVED_DATA` set, it also checks the built helper through a sandboxed app.
Debug and Local helpers must accept an ad-hoc signed caller without an Apple
certificate. `SNAPO_TEST_CONFIGURATION` selects the configuration and defaults to
Debug; it must match the helper being tested.

To test Release caller restrictions, build the Release helper and run:

```sh
SNAPO_TEST_CONFIGURATION=Release \
  DEVICE_MANAGER_SIGNING_IDENTITY='Apple Development: Your Name (CERTIFICATE_ID)' \
  bash app-macos/StandaloneTests/AndroidHostSecurity/test.sh /path/to/Release/AndroidHostService.xpc
```

The checks copy the Xcode-built helper and re-sign it for temporary apps with unique
identifiers. Xcode and both signing tests use `scripts/write-host-constraint.sh`
to generate the same launch policy. They verify
an authorized caller, an unrelated app signed by the same developer, a forged
identifier signed ad-hoc, and a repackaged helper with its signature unchanged.
They test the listener both with and without the launch constraint. Set
`SNAPO_TEST_OTHER_SIGNING_IDENTITY` to an identity from a different developer team
to check that team mismatch also fails. No ADB server or emulator is started.
Failed checks leave temporary artifacts for diagnosis.

### ADB executable discovery

The Mac app checks these locations in order:

1. `SNAPO_ADB`, if set. A full path, `~/` path, or command name from `PATH` is
   accepted. An invalid override reports an error without falling back.
2. `ANDROID_HOME/platform-tools/adb`.
3. `ANDROID_SDK_ROOT/platform-tools/adb`.
4. `~/Library/Android/sdk/platform-tools/adb`.
5. `adb` in the inherited `PATH`.
6. `/opt/homebrew/bin/adb` and `/usr/local/bin/adb`.

No shell is launched and no shell startup files are read. Paths containing spaces
are passed directly to the process API. The app forwards only these four discovery
variables to the helper. Startup always targets the app's local endpoint, even if
inherited ADB server variables point elsewhere. A custom wrapper must honor that
endpoint. The command uses `adb -L tcp:5037 start-server`; ADB treats the numeric
host form `tcp:127.0.0.1:5037` as remote and refuses to start it.
`SNAPO_ADB` never forces startup when a listener already exists.

Finder launches do not inherit variables set only in `.zshrc` or `.zprofile`.
To use a custom location, quit Snap-O and launch its executable from Terminal:

```sh
SNAPO_ADB="/custom/platform-tools/adb" /Applications/Snap-O.app/Contents/MacOS/Snap-O
```

For Finder launches in the current login session, set the launch environment before
reopening the app:

```sh
launchctl setenv SNAPO_ADB "/custom/platform-tools/adb"
```

Remove that override with `launchctl unsetenv SNAPO_ADB`.
Emulator SDK discovery still checks `ANDROID_HOME`, `ANDROID_SDK_ROOT`, and
`~/Library/Android/sdk`.
AVDs use the SDK's standard discovery paths. The helper uses `avdmanager` for
creation. It runs the bundled `SystemImagePackages.java` with the repository
library from the selected SDK’s Command-line Tools. The SDK resolves the package
list once, then installs the approved packages. Delete moves stopped AVDs and their configuration
to Trash. Emulator logs are written to `~/Library/Logs/Snap-O/Emulators`.

Before a release, also run the signing and notarization checks in
[release/README.md](../../../release/README.md). A development-signed smoke test
does not verify notarization or distribution policy.

### Real ADB startup check

Set `SNAPO_TEST_ADB` to a recent SDK `adb` executable when running `test.sh`.
This optional check starts, stops, and restarts ADB on an ephemeral port. It restricts
USB discovery to a nonexistent test device and disables automatic emulator and mDNS
connections. The normal server on port 5037 is left alone.
