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
# One disk image and one appcast per architecture, so Apple Silicon can move to a newer macOS
# while Intel stays on the oldest one Lince supports. Each build's Info.plist points at its own
# appcast (LINCE_APPCAST); "appcast.xml" stays the Apple Silicon feed, which every earlier
# version already reads.   label:architecture:appcast
VARIANTS=("apple-silicon:arm64:appcast.xml" "intel:x86_64:appcast-intel.xml")
GENERATE_APPCAST="$ROOT/build/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast"
# Where a variant's files are, as variant_dmg <label>, and so on.
variant_updates() { echo "$OUT/$1/updates"; }
variant_dmg() { echo "$OUT/$1/updates/Lince-$VERSION-$1.dmg"; }
# Release notes, named like the disk image so generate_appcast puts them in the appcast.
variant_notes() { echo "$OUT/$1/updates/Lince-$VERSION-$1.md"; }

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
    {
        echo "version=$VERSION"; echo "tag=$TAG"
        echo "files<<EOF"
        for v in "${VARIANTS[@]}"; do
            IFS=: read -r label _ appcast <<<"$v"
            echo "$(variant_dmg "$label")"; echo "$(variant_updates "$label")/$appcast"
        done
        echo "EOF"
    } >> "$GITHUB_OUTPUT"
}

# ---------------------------------------------------------------- publish
publish() {
    step "Publish $TAG on GitHub"
    local assets=() v label appcast first=""
    for v in "${VARIANTS[@]}"; do
        IFS=: read -r label _ appcast <<<"$v"
        [ -f "$(variant_dmg "$label")" ] && [ -f "$(variant_updates "$label")/$appcast" ] \
            || fail "nothing to publish in $OUT/$label; run --build first"
        [ -s "$(variant_notes "$label")" ] || fail "no release notes at $(variant_notes "$label")"
        assets+=("$(variant_dmg "$label")" "$(variant_updates "$label")/$appcast")
        [ -n "$first" ] || first="$label"
    done
    # On GitHub, the notes end with how to check the download.
    local github_notes="$OUT/github-notes.md" tag_args=(--target "$COMMIT")
    {
        cat "$(variant_notes "$first")"
        printf '\n---\n\n**Apple Silicon** Macs: `Lince-%s-apple-silicon.dmg`. **Intel** Macs: `Lince-%s-intel.dmg`.\n' "$VERSION" "$VERSION"
        printf '\nVerify that a disk image was built from this repository by the [release workflow](https://github.com/%s/blob/%s/.github/workflows/release.yml):\n\n```sh\ngh attestation verify Lince-%s-apple-silicon.dmg --repo %s\n```\n' \
            "$REPO" "$TAG" "$VERSION" "$REPO"
    } > "$github_notes"
    # The workflow runs on a pushed tag; a --local release creates the tag.
    [ -n "$(git ls-remote --tags origin "refs/tags/$TAG")" ] && tag_args=(--verify-tag)
    gh release create "$TAG" --repo "$REPO" "${tag_args[@]}" --title "Lince $VERSION" \
        --notes-file "$github_notes" "${assets[@]}"

    step "Check the published feeds"
    sleep 3
    local feed
    for v in "${VARIANTS[@]}"; do
        IFS=: read -r label _ appcast <<<"$v"
        feed=$(curl -fsSL "https://github.com/$REPO/releases/latest/download/$appcast") || fail "latest $appcast isn't downloadable"
        grep -q "<sparkle:version>$BUILD</sparkle:version>" <<<"$feed" || fail "latest $appcast doesn't list build $BUILD"
    done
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
# Builds, signs, notarizes and packs one architecture: build_variant label architecture appcast.
build_variant() {
local label="$1" arch="$2" appcast_name="$3"
local dir="$OUT/$label"
local ARCHIVE="$dir/Lince.xcarchive" APP="$dir/export/Lince.app"
local DMG APPCAST="$dir/updates/$appcast_name"
DMG="$(variant_dmg "$label")"
mkdir -p "$dir/updates"
printf '%s\n' "$RELEASE_NOTES" > "$(variant_notes "$label")"

step "Archive ($label, $arch)"
xcodebuild -project Lince.xcodeproj -scheme Lince -configuration Release \
    -derivedDataPath "build/DerivedData-$label" -clonedSourcePackagesDirPath build/SourcePackages \
    -archivePath "$ARCHIVE" ARCHS="$arch" ONLY_ACTIVE_ARCH=NO LINCE_APPCAST="$appcast_name" \
    CURRENT_PROJECT_VERSION="$BUILD" archive -quiet

step "Export with Developer ID ($label)"
xcodebuild -exportArchive -archivePath "$ARCHIVE" \
    -exportOptionsPlist scripts/ExportOptions.plist -exportPath "$dir/export" -quiet

step "Check signatures ($label)"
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
# Only the architecture this disk image is for: the app and the command line tool. (Sparkle's
# prebuilt framework always has both, and is already signed.)
while IFS= read -r -d '' item; do
    [ "$(lipo -archs "$item")" = "$arch" ] || fail "$item isn't $arch only: $(lipo -archs "$item")"
done < <(find "$APP/Contents/MacOS" "$APP/Contents/Helpers" \
            -maxdepth 1 -type f -perm -u+x -print0)
[ "$(/usr/libexec/PlistBuddy -c 'Print :SUFeedURL' "$APP/Contents/Info.plist")" = "https://github.com/$REPO/releases/latest/download/$appcast_name" ] \
    || fail "the app doesn't read the $appcast_name feed"

# ---------------------------------------------------------------- notarize the app
# The app carries its own stapled ticket, so it opens without an online check even once
# it's been copied out of the disk image.
if ! $NOTARIZE; then
    step "Skipping app notarization (dry run)"
else
    step "Notarize the app ($label; this usually takes a few minutes)"
    ditto -c -k --keepParent "$APP" "$dir/Lince-notarize.zip"
    notarize "$dir/Lince-notarize.zip"
    rm -f "$dir/Lince-notarize.zip"
    xcrun stapler staple "$APP"
    xcrun stapler validate "$APP" || fail "notarization ticket isn't stapled to the app"
    spctl -a -t exec -vv "$APP" 2>&1 | grep -q 'source=Notarized Developer ID' \
        || fail "Gatekeeper doesn't accept the app"
fi

# ---------------------------------------------------------------- disk image
# The same .dmg serves people downloading from GitHub (drag Lince to Applications) and Sparkle,
# which installs updates straight from disk images.
step "Make disk image ($label)"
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
    step "Notarize the disk image ($label)"
    notarize "$DMG"
    xcrun stapler staple "$DMG"
    xcrun stapler validate "$DMG" || fail "notarization ticket isn't stapled"
    spctl -a -t open --context context:primary-signature -vv "$DMG" 2>&1 | grep -q 'source=Notarized Developer ID' \
        || fail "Gatekeeper doesn't accept the disk image"
fi

# ---------------------------------------------------------------- appcast
step "Write appcast ($label)"
"$GENERATE_APPCAST" \
    ${SPARKLE_AUTH[@]+"${SPARKLE_AUTH[@]}"} \
    --download-url-prefix "https://github.com/$REPO/releases/download/$TAG/" \
    --embed-release-notes \
    --full-release-notes-url "https://github.com/$REPO/blob/main/CHANGELOG.md" \
    --link "https://github.com/$REPO" \
    -o "$APPCAST" \
    "$dir/updates"
grep -q 'sparkle:edSignature=' "$APPCAST" || fail "appcast has no EdDSA signature"
grep -q "<sparkle:version>$BUILD</sparkle:version>" "$APPCAST" || fail "appcast doesn't list build $BUILD"
grep -q '<description' "$APPCAST" || fail "appcast has no release notes"
# Sparkle keeps Intel Macs off an arm64-only update by itself; there's no such rule for Intel.
[ "$arch" != arm64 ] || grep -q '<sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>' "$APPCAST" \
    || fail "the Apple Silicon appcast doesn't require arm64"

step "SHA-256"
(cd "$dir/updates" && shasum -a 256 "$(basename "$DMG")" "$(basename "$APPCAST")")
echo "App:     $APP"
echo "DMG:     $DMG"
echo "Appcast: $APPCAST"
}

rm -rf "$OUT"
xcodegen generate --quiet
for v in "${VARIANTS[@]}"; do
    IFS=: read -r label arch appcast <<<"$v"
    build_variant "$label" "$arch" "$appcast"
done
outputs

case "$MODE" in
    dry-run|notarize)
        step "Finished ($MODE)"
        echo "Disk images and appcasts: $OUT/*/updates"
        ;;
    build) step "Built; the workflow attests and publishes next" ;;
    local) publish ;;
esac
