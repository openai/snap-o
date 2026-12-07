# Releasing Snap-O

Run commands below from the repository root. Check product behavior and version metadata against the source commit being released.

## Choose the version and scope

Choose a `MAJOR.MINOR.PATCH` version newer than the relevant public versions. Inspect any existing tag, release, appcast entry, or Maven upload before resuming; never replace a published version.

Choose `mac`, `android`, or `both` from the changes since the last public versions:

- For macOS, use the latest published [GitHub Release](https://github.com/openai/snap-o/releases). An Android-only tag may be newer.
- For each Android library, check its latest public Maven metadata and files. A tag or successful staging run does not prove publication.

Fetch the required Git refs, then run:

```bash
bash release/preflight.sh \
  --snapo-dir . \
  --ref <source-commit> \
  --candidate <target-version> \
  --mac-base <published-macos-tag> \
  --android-base <public-android-tag>
```

The script reports changed files and protocol definitions at `--ref` (default: `HEAD`), plus public GitHub release and appcast data. Use this report with the criteria below to choose release scope and required tests. The macOS base defaults to the latest public release; supply the Android base after checking Maven. Repeat the comparison if libraries have different public versions. Resolve missing refs, bases, and protocol definitions before continuing. Local edits are shown but are not included in the comparison.

## Check protocol changes

Complete this review before updating the version, including for mac-only releases. Compare the [protocol definitions](../contracts), Android command handlers and payloads, and Mac, web, and CLI clients. Check new or moved code as well as the paths listed by preflight.

- Record old and new Network and Tweaks protocol numbers, client-supported versions, and the versions that enable optional features. List changes to commands, events, fields, and behavior.
- Classify changes as none, additive, or breaking. Record the required version bump, or explain why keeping the number is compatible and how clients detect new features. An unchanged constant does not prove the API is unchanged.
- Version against the last published contract. Keep its number when compatible, or increment it once for breaking changes in the next release. New contracts start at 1. Do not increment again for intermediate unreleased revisions or add compatibility fallbacks for them.
- Check clients before bumping a server number. Network and Tweaks CLIs require an exact supported version. Bundled frontends use their matching Android server without negotiating a protocol version. Older Tweaks clients used version thresholds to enable features. See the [Tweaks](../docs/tweaks-protocol.md) and [interception](../contracts/network/interception.md) definitions.
- For changed protocols or version handling, test new clients with public servers, public clients with new servers, and the new pair. Check the changed feature and the error or fallback when it is unavailable. Use existing tests where they cover these cases.

Record the decision and test results with the source SHA. Fix failures and merge required protocol, client, and test changes before the version update. Repeat the review if later source changes affect it.

## Build and test

Run the normal checks for changed code. Use the setup and commands in the [macOS/web](../.github/workflows/mac.yml), [Android](../.github/workflows/android.yml), and [CLI](../.github/workflows/snapo-cli.yml) workflows. Confirm CI passed on the commit being released.

Before the version update, run the macOS build for `mac` or `both`, and Android publication validation for `android` or `both`:

```bash
(cd app-macos && \
  xcodebuild -project Snap-O.xcodeproj -scheme Snap-O \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build)

./gradlew --no-daemon validateMavenCentralRelease
```

Publication validation builds release artifacts and metadata. Demo apps are built by normal Android CI. Use `build/reports/maven-central/publications.tsv` for the Android library coordinates.

The Android release workflow requires successful Android CI on the exact source commit from `main`, including the full authoring suite. It then runs the independent consumer smoke test described in [authoring package preparation](authoring.md). If path filters skipped CI, manually run the Android workflow on `main` while it points to the source commit.

Test the release workflow before updating the version when build, signing, packaging, or publishing code changes. Check changes to the Xcode project, macOS build scripts, source CI, and frontend build files against the release workflow's setup. Source-only changes still need normal tests, but do not require an extra release workflow run when that workflow is unchanged.

For AndroidHostService signing changes, also run the [signed XPC security checks](../app-macos/StandaloneTests/DeviceManager/README.md#xpc-security-checks) against a Release build.
Inspect the final exported helper with `codesign --display --verbose=6 <path-to-AndroidHostService.xpc>`.
Its responsible-process constraint must contain the app's signing identifier and developer team.
Unexpanded build variables, an empty team, or a missing constraint fail this check.
Re-signing must preserve or regenerate the constraint for the final signing identity.

For a macOS test run, verify the signed and notarized app, then open a temporary copy and confirm it works. Keep the installed prior release for the Sparkle update test. Android test runs must validate files without publishing them. Fix failures and repeat affected checks after changes.

To test the release scripts:

```bash
python3 -m unittest discover -s release/tests -p 'test_*.py' -v
```

For changes to the authoring packages, also follow [authoring package preparation](authoring.md). This validates the Gradle plugin with its bundled host SDK, and independent Example tool without uploading packages.

### Test Android library consumers

Android CI stages the release AARs once. Six independent apps use those files on two stacks. The baseline uses Gradle 9.1.0, AGP 9.0.0, Kotlin 2.2.10, and SDK 36. The current stack uses the demo apps’ tools and dependency versions. Both build debug and minified release APKs. JVM tests exercise the network adapters, JSON serialization, overlay controls, and no-op behavior.

Install JDK 17, Android SDK platforms 36 and 37.2, and Gradle 9.1.0. Run `python3 release/consumers/check.py` from the root. Use `--baseline-gradle /path/to/gradle` to set the path to Gradle 9.1.0.

The job summary shows which versions change when an app adds Snap-O. It also compares each compile and runtime classpath with the release in [reference.json](consumers/reference.json). If the results differ, review `release/consumers/build/reference.json`. To accept the changes, copy that file to `release/consumers/reference.json`. Explain which apps need newer dependencies and why. Once the release reaches Maven Central, update the reference version and clear the recorded changes.

## Update the version and tag

Use a clean checkout based on current `main`. Update `VERSION` and `.codex-plugin/plugin.json` together:

```text
VERSION = MAJOR.MINOR.PATCH
BUILD_NUMBER = YYYYMMDD.NN
```

The plugin version must match `VERSION`, which supplies the macOS app and Maven versions. `BUILD_NUMBER` is the Sparkle version; it must be higher than the top public appcast build. Use the release date and a sequence number for that day.

Keep the version PR limited to those two files. Repeat the applicable build/publication checks, merge the PR, and confirm required PR and main checks pass. Repeat a release test run if packaging changed or the earlier run did not cover the final source.

Tag the validated version-update commit with `VERSION`, without a `v` prefix. Confirm it is reachable from `main`. Retry failed workflow steps on the same tag only if source is unchanged. If source must change after tagging, use a new release version. Do not move the tag or replace Maven files.

## Check the final macOS files

A tagged build must produce `Snap-O.dmg`, `Snap-O.dmg.sha256`, and a generated Sparkle `<item>`. The checksum file contains only the SHA-256 digest. Compare it with the final DMG. Test builds may omit the checksum and Sparkle item.

Mount the DMG and check the app's signature, notarization, bundled CLIs and Android reader. Confirm the app version and build match the tag. Test relevant CLI commands, including route loading if interception changed. `snapo --help`, `snapo network --help`, `snapo tweaks --help`, `snapo-network --help`, and `snapo-tweaks --help` must exit successfully; a notarization check alone is not enough.

Open a temporary copy of the final app and confirm the changed flows work. Review the release notes before publishing.

## Publish Android libraries

For each library in the tag's generated `publications.tsv`, check the staged POM, Gradle metadata, AAR, sources, javadocs, and signatures before publishing.

Confirm `tool-core` appears in the publication manifest and in the Network and Tweaks runtime dependencies. Its AAR must not contribute a tool descriptor, frontend ZIP, or initialization provider. Core API changes must pass the independent Example build and HTTP routing/streaming tests, including client disconnect cancellation.

For Network and Tweaks AARs, also verify the generated tool descriptor and the frontend ZIP under `assets/snapo/inspectors/<id>/`. The ZIP must contain `index.html` and its referenced assets.

Keep unused icons, preview data, tests, and source maps out of frontend ZIPs. Verify that the Material Symbols license and notice remain in each AAR's Android assets.

After Maven Central finishes publishing, fetch each library's POM, Gradle metadata, AAR, sources, and javadocs directly from Maven Central. Also resolve all modules from a clean Android Gradle project using the Android plugin, `google()`, and `mavenCentral()`. Direct Central-only checks must skip transitive dependencies because AndroidX and Compose may require Google's repository.

## Release notes and website

Describe user-visible changes since the last public macOS release in short, plain sentences. Before claiming a bug fix, check that the bug existed in that release. Omit fixes for regressions introduced and fixed within the unreleased changes.

Publish the GitHub Release with the version alone as its title and the final DMG and checksum under their exact filenames. Confirm the DMG download works before updating the appcast.

Use the generated Sparkle item without changing or regenerating its signature. Check its app version, build number, minimum macOS version, byte length, URL, and signature. Add it to the latest `gh-pages` appcast after the channel description. Preserve prior entries.

Embed cumulative HTML in each new macOS item's `<description sparkle:format="html">`. Include the approved notes for that release and the published notes for earlier appcast releases, newest first. Sparkle does not fetch GitHub Release bodies automatically.

Wrap each release in a sibling `<section data-sparkle-version="BUILD_NUMBER">`. Use the appcast build number, not the marketing version. Sparkle adds `sparkle-installed-version` to the installed build's section. Hide that section and every older sibling:

```html
<style>
section.sparkle-installed-version,
section.sparkle-installed-version ~ section { display: none; }
</style>
<section data-sparkle-version="20261001.01">
  <h2>13.0.2</h2>
  <ul><li>No more prompt when discarding unsaved captures.</li></ul>
</section>
<section data-sparkle-version="20260930.02">
  <h2>13.0.1</h2>
  <!-- Published notes for this version. -->
</section>
```

Keep an empty section marker when a historical release has no notes. Preserve each release's wording. Use GitHub's rendered release bodies (`application/vnd.github.html+json`) and retain normal HTML escaping. See [Sparkle's installed-version filtering](https://sparkle-project.org/documentation/publishing/#adapting-release-notes-based-on-currently-installed-version).

Wrap the HTML document in CDATA. If it contains `]]>`, split the CDATA section or XML-escape the text instead. Adding the description must preserve the generated version fields, enclosure, and signature. Preserve all historical appcast items.

Update the Markdown sources in `docs/` for the released functionality. Use the exact release tag for macOS and the latest public Maven version of each Android library. Do not publish dependencies or features that users cannot download. Keep unrelated page design and assets unchanged.

Build and preview the docs using [Documentation sources](../docs/README.md#build-and-preview). Check examples against the released APIs, CLI, definitions in `contracts/`, and [Tweaks protocol reference](../docs/tweaks-protocol.md).

Check appcast XML, HTML with a browser or HTML5 parser, links, assets, dependency versions, and API/CLI examples. Confirm the updated pages and appcast are public. Check that the newest section matches the approved release notes. Preview both a one-version update and a skipped-version update; only releases newer than the installed build should appear. Check the downloaded DMG against its checksum. Use a prior published Snap-O app to confirm Sparkle displays those notes, then installs the new version.

Android-only releases also need affected dependency examples and guides updated after Maven publication. If no page needs a change, record why.

## Finish

Record the version, source/tag SHA, protocol decisions, test results, release URLs, and website changes. Include build run URLs and any unfinished checks.

Do not mark the release complete while a required publication, website change, app confirmation, Maven resolution, or Sparkle upgrade test is pending.
