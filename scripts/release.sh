#!/bin/bash
# Builds, notarizes (app and disk image) and publishes a Lince release on GitHub as a .dmg,
# with the Sparkle appcast.
#
# Releases are normally made by the Release workflow (.github/workflows/release.yml): push a
# tag v<MARKETING_VERSION> and it runs this script on a GitHub-hosted Mac, attests the build
# provenance and publishes. See docs/RELEASING.md.
#
#   scripts/release.sh --notarize   Like --dry-run, but also notarizes and staples the app and the
#                                   disk image. Nothing is published.
#   scripts/release.sh --dry-run    Build, sign, make the disk image and write the appcast on
#                                   this Mac, without notarizing or publishing.
#   scripts/release.sh --build      (workflow) Build, sign, notarize and write the appcast.
#   scripts/release.sh --publish    (workflow) Publish what --build made as a GitHub release.
#   scripts/release.sh --local      Build and publish from this Mac. The release then has no
#                                   build provenance, so "gh attestation verify" fails for it.
#                                   Only for when the workflow can't run.
#   --notes FILE                    Markdown release notes, instead of the version's section
#                                   of CHANGELOG.md.
#
# The version is MARKETING_VERSION in project.yml; the build number (what Sparkle compares)
# is the commit count. Before releasing, bump MARKETING_VERSION and give the version a section
# in CHANGELOG.md ("## [0.2.0] - date"), and commit. That section becomes the release notes on
# GitHub and in Sparkle's update window.
#
# Signing and notarizing need the Developer ID Application certificate in a keychain, plus:
#   - notarization: NOTARY_KEY_FILE and NOTARY_KEY_ID (an App Store Connect API key), plus
#     NOTARY_ISSUER_ID for a Team key (an Individual key has none), or else the notarytool
#     keychain profile "lince-notary";
#   - the appcast: SPARKLE_KEY_FILE (the exported EdDSA private key), or else the key in the
#     login keychain.
set -euo pipefail

REPO="pantulis/lince"
NOTARY_PROFILE="lince-notary"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

MODE=""
NOTES=""
while [ $# -gt 0 ]; do
    case "$1" in
        --dry-run|--notarize|--build|--publish|--local) [ -z "$MODE" ] || { echo "Choose one mode" >&2; exit 2; }; MODE="${1#--}" ;;
        --notes) NOTES="$2"; shift ;;
        *) echo "Unknown option: $1" >&2; exit 2 ;;
    esac
    shift
done
if [ -z "$MODE" ]; then
    sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
fi

step() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
fail() { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }

if [ -n "${NOTARY_KEY_FILE:-}" ]; then
    NOTARY_AUTH=(--key "$NOTARY_KEY_FILE" --key-id "${NOTARY_KEY_ID:?}")
    # Team keys have an issuer ID; Individual keys don't.
    [ -n "${NOTARY_ISSUER_ID:-}" ] && NOTARY_AUTH+=(--issuer "$NOTARY_ISSUER_ID")
else
    NOTARY_AUTH=(--keychain-profile "$NOTARY_PROFILE")
fi
SPARKLE_AUTH=()
[ -n "${SPARKLE_KEY_FILE:-}" ] && SPARKLE_AUTH=(--ed-key-file "$SPARKLE_KEY_FILE")

# Submits a file to Apple's notary service and waits; prints the log and stops if it's rejected.
notarize() {
    local result id
    result=$(xcrun notarytool submit "$1" "${NOTARY_AUTH[@]}" --wait 2>&1) || true
    echo "$result"
    if ! grep -q 'status: Accepted' <<<"$result"; then
        id=$(awk '/^ +id:/ {print $2; exit}' <<<"$result")
        [ -n "$id" ] && xcrun notarytool log "$id" "${NOTARY_AUTH[@]}" || true
        fail "notarization of $(basename "$1") wasn't accepted"
    fi
}

VERSION=$(awk '/^ +MARKETING_VERSION:/ {print $2; exit}' project.yml)
[ -n "$VERSION" ] || fail "couldn't read MARKETING_VERSION from project.yml"
BUILD=$(git rev-list --count HEAD)
TAG="v$VERSION"
COMMIT=$(git rev-parse HEAD)
OUT="$ROOT/build/release/$VERSION"
ARCHIVE="$OUT/Lince.xcarchive"
APP="$OUT/export/Lince.app"
DMG="$OUT/updates/Lince-$VERSION.dmg"
APPCAST="$OUT/updates/appcast.xml"
# Release notes. Named like the disk image so generate_appcast puts them in the appcast.
NOTES_FILE="$OUT/updates/Lince-$VERSION.md"

# Prints the body of a version's section of CHANGELOG.md, with relative links made absolute so
# they work on GitHub's release page and in the update window.
changelog_section() {
    [ -f CHANGELOG.md ] || return 0
    awk -v v="$1" '
        /^## / { if (found) exit; if (index($0, "## [" v "]") == 1 || index($0, "## " v " ") == 1) { found = 1; next } }
        /^\[[^]]+\]: / { if (found) exit }
        found { print }
    ' CHANGELOG.md \
        | sed -e '/./,$!d' | sed -e ':a' -e '/^\n*$/{$d;N;ba' -e '}' \
        | perl -pe "s{\]\((?!https?://|#|mailto:)([^)]+)\)}{](https://github.com/$REPO/blob/$TAG/\$1)}g"
}

# Hands the file paths to the workflow's later steps.
outputs() {
    [ -n "${GITHUB_OUTPUT:-}" ] || return 0
    { echo "version=$VERSION"; echo "tag=$TAG"; echo "dmg=$DMG"; echo "appcast=$APPCAST"; } >> "$GITHUB_OUTPUT"
}

# ---------------------------------------------------------------- publish
publish() {
    step "Publish $TAG on GitHub"
    [ -f "$DMG" ] && [ -f "$APPCAST" ] || fail "nothing to publish in $OUT; run --build first"
    [ -s "$NOTES_FILE" ] || fail "no release notes at $NOTES_FILE"
    # On GitHub, the notes end with how to check the download.
    local github_notes="$OUT/github-notes.md" tag_args=(--target "$COMMIT")
    {
        cat "$NOTES_FILE"
        printf '\n---\n\nVerify that this disk image was built from this repository by the [release workflow](https://github.com/%s/blob/%s/.github/workflows/release.yml):\n\n```sh\ngh attestation verify %s --repo %s\n```\n' \
            "$REPO" "$TAG" "$(basename "$DMG")" "$REPO"
    } > "$github_notes"
    # The workflow runs on a pushed tag; a --local release creates the tag.
    [ -n "$(git ls-remote --tags origin "refs/tags/$TAG")" ] && tag_args=(--verify-tag)
    gh release create "$TAG" --repo "$REPO" "${tag_args[@]}" --title "Lince $VERSION" \
        --notes-file "$github_notes" "$DMG" "$APPCAST"

    step "Check the published feed"
    sleep 3
    local feed
    feed=$(curl -fsSL "https://github.com/$REPO/releases/latest/download/appcast.xml") || fail "latest appcast isn't downloadable"
    grep -q "<sparkle:version>$BUILD</sparkle:version>" <<<"$feed" || fail "latest appcast doesn't list build $BUILD"
    echo "Released Lince $VERSION (build $BUILD): https://github.com/$REPO/releases/tag/$TAG"
}

if [ "$MODE" = publish ]; then
    publish
    exit 0
fi

# ---------------------------------------------------------------- checks
step "Lince $VERSION (build $BUILD) from $(git rev-parse --short HEAD)"
if [ -n "$(git status --porcelain)" ]; then
    [ "$MODE" = dry-run ] || [ "$MODE" = notarize ] && echo "warning: uncommitted changes (allowed in a dry run)" \
        || fail "uncommitted changes; commit or stash them first"
fi
[ -z "$NOTES" ] || [ -f "$NOTES" ] || fail "notes file not found: $NOTES"
case "$MODE" in
    build)
        # In the workflow: the pushed tag must match project.yml and point at a commit on main.
        [ "${GITHUB_REF_NAME:-}" = "$TAG" ] || fail "tag ${GITHUB_REF_NAME:-?} doesn't match MARKETING_VERSION $VERSION (expected $TAG)"
        git fetch -q origin main
        git merge-base --is-ancestor "$COMMIT" origin/main || fail "$TAG isn't on main"
        gh api "repos/$REPO/releases/tags/$TAG" >/dev/null 2>&1 && fail "release $TAG already exists; bump MARKETING_VERSION"
        ;;
    local)
        [ "$(git rev-parse --abbrev-ref HEAD)" = main ] || fail "releases are made from main"
        git fetch -q origin main
        [ "$COMMIT" = "$(git rev-parse origin/main)" ] || fail "main isn't pushed (or is behind origin/main)"
        gh api "repos/$REPO/releases/tags/$TAG" >/dev/null 2>&1 && fail "release $TAG already exists; bump MARKETING_VERSION"
        [ "$(gh api user -q .login)" = pantulis ] || fail "gh isn't using the pantulis account (gh auth switch -u pantulis)"
        echo "warning: a release published from this Mac has no build provenance attestation"
        ;;
esac
if [ -n "$NOTES" ]; then
    RELEASE_NOTES=$(cat "$NOTES")
else
    RELEASE_NOTES=$(changelog_section "$VERSION")
fi
if [ -z "$(tr -d '[:space:]' <<<"$RELEASE_NOTES")" ]; then
    [ "$MODE" = dry-run ] || [ "$MODE" = notarize ] && echo "warning: CHANGELOG.md has no section for $VERSION (allowed in a dry run)" \
        || fail "CHANGELOG.md has no section for $VERSION; add \"## [$VERSION] - $(date +%Y-%m-%d)\" with its notes, or pass --notes FILE"
    RELEASE_NOTES="Lince $VERSION"
fi
NOTARIZE=true
[ "$MODE" = dry-run ] && NOTARIZE=false

# ---------------------------------------------------------------- build
rm -rf "$OUT"
mkdir -p "$OUT/updates"
printf '%s\n' "$RELEASE_NOTES" > "$NOTES_FILE"

step "Archive"
xcodegen generate --quiet
xcodebuild -project Lince.xcodeproj -scheme Lince -configuration Release \
    -derivedDataPath build/DerivedData -archivePath "$ARCHIVE" \
    CURRENT_PROJECT_VERSION="$BUILD" archive -quiet

step "Export with Developer ID"
xcodebuild -exportArchive -archivePath "$ARCHIVE" \
    -exportOptionsPlist scripts/ExportOptions.plist -exportPath "$OUT/export" -quiet

step "Check signatures"
codesign --verify --deep --strict "$APP" || fail "signature check failed"
while IFS= read -r -d '' item; do
    info=$(codesign -dvv "$item" 2>&1)
    grep -q '^Authority=Developer ID Application' <<<"$info" || fail "not Developer ID signed: $item"
    grep -q 'flags=.*runtime' <<<"$info" || fail "no hardened runtime: $item"
    grep -q '^Timestamp=' <<<"$info" || fail "no secure timestamp: $item"
    if codesign -d --entitlements - --xml "$item" 2>/dev/null | grep -q get-task-allow; then
        fail "debugging entitlement present: $item"
    fi
done < <(find "$APP" \( -name "*.app" -o -name "*.xpc" -o -name "*.framework" -o -perm -u+x -type f \) \
            -not -path "*/Resources/*" -not -path "*/Headers/*" -print0 | sort -z -u)
[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")" = "$BUILD" ] \
    || fail "build number in the app isn't $BUILD"

# ---------------------------------------------------------------- notarize the app
# The app carries its own stapled ticket, so it opens without an online check even once
# it's been copied out of the disk image.
if ! $NOTARIZE; then
    step "Skipping app notarization (dry run)"
else
    step "Notarize the app (this usually takes a few minutes)"
    ditto -c -k --keepParent "$APP" "$OUT/Lince-notarize.zip"
    notarize "$OUT/Lince-notarize.zip"
    rm -f "$OUT/Lince-notarize.zip"
    xcrun stapler staple "$APP"
    xcrun stapler validate "$APP" || fail "notarization ticket isn't stapled to the app"
    spctl -a -t exec -vv "$APP" 2>&1 | grep -q 'source=Notarized Developer ID' \
        || fail "Gatekeeper doesn't accept the app"
fi

# ---------------------------------------------------------------- disk image
# The same .dmg serves people downloading from GitHub (drag Lince to Applications) and Sparkle,
# which installs updates straight from disk images.
step "Make disk image"
# dmgbuild lays out the window (background, icon positions) without scripting Finder. It's kept
# in a private Python environment under build/.
DMGBUILD="$ROOT/build/dmgbuild-env/bin/dmgbuild"
if [ ! -x "$DMGBUILD" ]; then
    python3 -m venv "$ROOT/build/dmgbuild-env"
    "$ROOT/build/dmgbuild-env/bin/pip" install --quiet "dmgbuild>=1.6,<2"
fi
[ -f design/dmg-background.tiff ] || scripts/make-dmg-background.sh
"$DMGBUILD" -s scripts/dmg-settings.py -D app="$APP" -D background="$ROOT/design/dmg-background.tiff" \
    "Lince" "$DMG" >/dev/null
codesign --sign "Developer ID Application" --timestamp "$DMG"
codesign --verify --strict "$DMG" || fail "disk image signature check failed"

# ---------------------------------------------------------------- notarize the disk image
# The disk image gets its own ticket too, so Gatekeeper accepts it when it's opened.
if ! $NOTARIZE; then
    step "Skipping disk image notarization (dry run)"
else
    step "Notarize the disk image"
    notarize "$DMG"
    xcrun stapler staple "$DMG"
    xcrun stapler validate "$DMG" || fail "notarization ticket isn't stapled"
    spctl -a -t open --context context:primary-signature -vv "$DMG" 2>&1 | grep -q 'source=Notarized Developer ID' \
        || fail "Gatekeeper doesn't accept the disk image"
fi

# ---------------------------------------------------------------- appcast
step "Write appcast"
"$ROOT/build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast" \
    ${SPARKLE_AUTH[@]+"${SPARKLE_AUTH[@]}"} \
    --download-url-prefix "https://github.com/$REPO/releases/download/$TAG/" \
    --embed-release-notes \
    --full-release-notes-url "https://github.com/$REPO/blob/main/CHANGELOG.md" \
    --link "https://github.com/$REPO" \
    -o "$APPCAST" \
    "$OUT/updates"
grep -q 'sparkle:edSignature=' "$APPCAST" || fail "appcast has no EdDSA signature"
grep -q "<sparkle:version>$BUILD</sparkle:version>" "$APPCAST" || fail "appcast doesn't list build $BUILD"
grep -q '<description' "$APPCAST" || fail "appcast has no release notes"

step "SHA-256"
(cd "$OUT/updates" && shasum -a 256 "$(basename "$DMG")" "$(basename "$APPCAST")")
outputs

case "$MODE" in
    dry-run|notarize)
        step "Finished ($MODE)"
        echo "App:     $APP"
        echo "DMG:     $DMG"
        echo "Appcast: $APPCAST"
        ;;
    build) step "Built; the workflow attests and publishes next" ;;
    local) publish ;;
esac
