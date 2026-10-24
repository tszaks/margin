# Releasing Margin

For maintainers. A release is a signed, notarized `Margin-<version>.zip` attached to a GitHub release.

`scripts/release.sh` does everything except tagging and publishing. It never pushes or creates a release; at the end it prints the exact `gh release create` command for you to run.

## One-time setup

### 1. Developer ID certificate

You need a **Developer ID Application** certificate (from an Apple Developer Program membership) in your login keychain. Check:

```sh
security find-identity -v -p codesigning | grep "Developer ID Application"
```

`release.sh` finds the identity by that name pattern. If you have more than one, set `MARGIN_SIGN_IDENTITY` to the full name, for example `"Developer ID Application: Your Name (TEAMID)"`.

### 2. Store notarization credentials

Notarization needs credentials. Store them **once** in your keychain under the profile name `margin-notary`. This is a step you run yourself; nothing in the repo does it for you, and no credential is ever written into the repo.

Pick one of the two ways.

**Option A: App Store Connect API key** (recommended, no password involved)

1. In [App Store Connect](https://appstoreconnect.apple.com/access/integrations/api), go to Users and Access > Integrations > App Store Connect API and create a key with the **Developer** role. Download the `.p8` file once (Apple only lets you download it once) and note the **Key ID** and the **Issuer ID**.
2. Run:

   ```sh
   xcrun notarytool store-credentials margin-notary \
     --key /path/to/AuthKey_XXXXXXXXXX.p8 \
     --key-id XXXXXXXXXX \
     --issuer YOUR-ISSUER-ID
   ```

**Option B: Apple ID and app-specific password**

1. At [account.apple.com](https://account.apple.com) > Sign-In and Security > App-Specific Passwords, create a password named for example "notarytool".
2. Run (it prompts for the password so it does not land in your shell history):

   ```sh
   xcrun notarytool store-credentials margin-notary \
     --apple-id you@example.com \
     --team-id YOURTEAMID
   ```

Check that it worked:

```sh
xcrun notarytool history --keychain-profile margin-notary
```

You should see a (possibly empty) history list and exit status 0. `release.sh` uses exactly this command to decide whether it can notarize.

## Cutting a release

1. **Pick the version.** Edit `MARKETING_VERSION` (for example `1.1.0`) and bump `CURRENT_PROJECT_VERSION` by one in `project.yml`. The app's Info.plist reads both.
2. **Update `CHANGELOG.md`.** Move the `[Unreleased]` entries under a new `## [x.y.z] - YYYY-MM-DD` heading. The text under that heading becomes the release notes.
3. **Run the tests** (see [building.md](building.md#test)) and make sure `main` is clean and pushed.
4. **Commit** the version and changelog change and push it to `main`.
5. **Build, sign, notarize:**

   ```sh
   scripts/release.sh
   ```

   It will:
   - generate the project and build a Release build (hardened runtime is on for Release only);
   - sign with the Developer ID Application identity from your keychain (`--options runtime --timestamp`);
   - verify with `codesign --verify --deep --strict` and check that the hardened runtime flag is set and the `margin` command is inside the bundle;
   - zip with `ditto -c -k --keepParent`;
   - submit to Apple with `notarytool submit --wait` and stop if the result is not `Accepted`;
   - staple the ticket, check with `stapler validate` and `spctl`, and zip again (the stapled app is what ships);
   - write `Margin-<version>.zip.sha256` and `release-notes.md` next to the zip.

   Artifacts go to `build/release/` (git-ignored), or to `$MARGIN_RELEASE_DIR`.

   If the `margin-notary` profile is missing, the script stops after signing and tells you to do the one-time setup. Do not publish that zip.
6. **Smoke test the zip** from a clean spot: unzip it, run `spctl -a -vvv -t exec Margin.app` (it should say `accepted`, `source=Notarized Developer ID`), open a Markdown file, toggle the preview, run `Margin.app/Contents/Resources/margin --help`.
7. **Tag and publish.** Tag the commit you built, push the tag, then run the `gh release create` command the script printed:

   ```sh
   git tag -a v1.1.0 -m "Margin 1.1.0"
   git push origin v1.1.0
   gh release create v1.1.0 build/release/Margin-1.1.0.zip build/release/Margin-1.1.0.zip.sha256 \
     --title "Margin 1.1.0" --notes-file build/release/release-notes.md
   ```

## Why hardened runtime needs no entitlements

Margin is not sandboxed and does not use the network itself. Under the hardened runtime it needs no entitlements: the preview's `WKWebView` runs its content in Apple's own WebKit helper processes, which are signed by Apple and carry their own entitlements, so the app does not need JIT, unsigned-memory or network-client entitlements. Margin does not load plug-ins or other third-party code. If a future change adds one of those, add the matching entitlement in a `.entitlements` file and re-verify the preview.

## If something goes wrong

- **Notarization "Invalid"**: `xcrun notarytool log <submission-id> --keychain-profile margin-notary` prints the reason. The usual causes are an unsigned nested binary, a missing hardened runtime flag, or a missing secure timestamp. The script handles all three for the main app.
- **`spctl` says "rejected, source=Unnotarized Developer ID"** before notarization: expected.
- **Wrong certificate picked**: set `MARGIN_SIGN_IDENTITY`.
