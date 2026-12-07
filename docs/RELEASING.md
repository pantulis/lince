# Releasing Lince

Releases are built, signed, notarized and published by the **Release** workflow
([`.github/workflows/release.yml`](../.github/workflows/release.yml)) on a GitHub-hosted Mac.
The workflow also attests the build provenance of the disk image and the appcast, so anyone
can check that a download was built by that workflow from this repository's source. See
[Verify your download](../README.md#verify-your-download).

## Making a release

1. In [`CHANGELOG.md`](../CHANGELOG.md), rename `## [Unreleased]` to the new version and
   date, for example `## [0.3.0] - 2027-01-15`, and start a new empty `## [Unreleased]`
   above it. Update the links at the bottom. Bump `MARKETING_VERSION` in `project.yml` to the
   same version. Commit and push to `main`.

   That section becomes the release notes, both on GitHub (with a note on how to verify the
   download) and in the update window, where **Version History** opens the whole changelog.
   The release stops before building if the version has no section. Write it for people who
   use Lince: what they can do now, and what's fixed.
2. Tag that commit with the same version and push the tag:
   ```sh
   git tag v0.3.0
   git push origin v0.3.0
   ```
3. In the repository's **Actions** tab, open the Release run and approve the `release`
   environment. The job then builds, notarizes (a few minutes per submission), attests and
   publishes the release with two disk images and their appcasts:
   `Lince-<version>-apple-silicon.dmg` with `appcast.xml`, and `Lince-<version>-intel.dmg` with
   `appcast-intel.xml`.

Each architecture has its own build, disk image and update feed (the app's `SUFeedURL`, set by
the `LINCE_APPCAST` build setting), so the two can support different macOS versions. Both are
built from `project.yml`'s deployment target today, macOS 15. To let Apple Silicon move
forward, give its build a higher `MACOSX_DEPLOYMENT_TARGET` in `build_variant` in
`scripts/release.sh`, and note it in the changelog; Sparkle then stops offering that update to
Macs on older systems. `appcast.xml` stays the Apple Silicon feed because every version up to
0.2.0 reads it, and its updates require arm64 so Intel Macs on those versions aren't offered
a build that can't run.

To test the build on your Mac first, run `scripts/release.sh --dry-run`. It builds, signs and
writes the appcasts without notarizing or publishing; `--notarize` also notarizes both disk
images, still without publishing. The notes it will use are in
`build/release/<version>/<architecture>/updates/Lince-<version>-<architecture>.md`.

If GitHub Actions is unavailable, `scripts/release.sh --local` releases from your Mac using
the keychain profile `lince-notary` and the Sparkle key in your login keychain. That release
has no provenance attestation, so mention it in the release notes.

## One-time setup

The signing secrets are stored as secrets of a `release` environment. They're never written to
the repository, and the workflow only gets them after you approve the run. Run these commands
yourself, in your own terminal: `gh secret set` reads each value from a file or prompts for it,
so nothing ends up in your shell history.

### 1. The `release` environment

Create it with you as the required reviewer, limited to version tags:

```sh
gh api -X PUT repos/pantulis/lince/environments/release --input - <<EOF
{
  "reviewers": [{ "type": "User", "id": $(gh api users/pantulis -q .id) }],
  "deployment_branch_policy": { "protected_branches": false, "custom_branch_policies": true }
}
EOF
gh api -X POST repos/pantulis/lince/environments/release/deployment-branch-policies \
  -f name='v*' -f type=tag
```

### 2. Developer ID certificate

In Keychain Access, find **Developer ID Application: Juan Lupion (33FY7WN3VV)** under
*My Certificates* (expand it to check its private key is there), right-click it, choose
**Export…** and save it as a `.p12` with a strong password. Then, in a terminal:

```sh
scripts/upload-signing-cert.sh path/to/DeveloperID.p12
```

It asks for the password, checks that it opens the file and that the file holds the
certificate and its private key, and only then uploads `DEVELOPER_ID_P12` and
`DEVELOPER_ID_P12_PASSWORD` together, so they always match. Keep the `.p12` and its password
somewhere safe, or delete the file. Use the script again when the certificate is renewed.

The certificate in a Keychain Access export is encrypted with RC2-40, which OpenSSL 3 and
later (such as Homebrew's `openssl`) refuse to decrypt, reporting what looks like a wrong
password. The script uses macOS's own `/usr/bin/openssl`, and the workflow uses `security
import`, which both read it.

### 3. Notarization API key

Notarization in CI uses an App Store Connect API key rather than your Apple ID. Open
[App Store Connect › Users and Access › Integrations](https://appstoreconnect.apple.com/access/integrations/api)
and choose **App Store Connect API** in the sidebar. Either kind of key works:

- **Team Keys** (needs the Account Holder or an Admin): if you only see **Request Access**,
  the Account Holder has to request it and accept the terms first. Create a key with the
  **Developer** role. Note its **Key ID** and the **Issuer ID** shown above the list.
- **Individual Keys**: generate your own key. It has a **Key ID** but no Issuer ID.

Download the `.p8` file (it can only be downloaded once). Then:

```sh
gh secret set NOTARY_API_KEY --env release --repo pantulis/lince < ~/Downloads/AuthKey_XXXXXXXXXX.p8
gh secret set NOTARY_KEY_ID --env release --repo pantulis/lince       # prompts: the Key ID
gh secret set NOTARY_ISSUER_ID --env release --repo pantulis/lince    # Team keys only: the Issuer ID
```

Keep the `.p8` somewhere safe (for example your password manager) and delete the download.

### 4. Sparkle signing key

The appcast is signed with the same EdDSA key whose public half is `SUPublicEDKey` in
`project.yml`. Use the backup you exported with `generate_keys -x`:

```sh
gh secret set SPARKLE_ED_PRIVATE_KEY --env release --repo pantulis/lince < ~/sparkle-lince-private-key.txt
```

### Check

```sh
gh secret list --env release --repo pantulis/lince
```

should list `DEVELOPER_ID_P12`, `DEVELOPER_ID_P12_PASSWORD`, `NOTARY_API_KEY`,
`NOTARY_KEY_ID`, `NOTARY_ISSUER_ID` (Team keys only) and `SPARKLE_ED_PRIVATE_KEY`.

## What the attestation does and doesn't prove

`gh attestation verify` checks a signed statement, recorded in the public Sigstore
transparency log, that the file's SHA-256 was produced by `.github/workflows/release.yml` in
`pantulis/lince` at a specific commit. Anyone can read that workflow and that commit's source.

It moves trust from "whatever was on the maintainer's Mac" to GitHub's build machines plus
code anyone can read. It doesn't make the build reproducible: you still trust GitHub's runners,
the Xcode on them, and the Swift packages pinned in `Package.resolved`.
