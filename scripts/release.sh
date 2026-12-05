#!/bin/bash
# Builds, notarizes (app and disk image) and publishes a Lince release on GitHub as a .dmg, with the Sparkle appcast.
#
#   scripts/release.sh [--notes FILE] [--dry-run]
#
# The version is MARKETING_VERSION in project.yml; the build number (what Sparkle compares)
# is the commit count. Bump MARKETING_VERSION and commit before releasing.
#
#   --notes FILE   Markdown release notes for the GitHub release (default: generated from commits)
#   --dry-run      Build, sign, make the disk image and write the appcast, but don't notarize
#                  or publish.
#
# Needs, on this Mac: the Developer ID Application certificate, the Sparkle EdDSA key in the
# login keychain, the notarytool profile "lince-notary", xcodegen, and gh logged in as pantulis.
set -euo pipefail

REPO="pantulis/lince"
NOTARY_PROFILE="lince-notary"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

DRY_RUN=false
NOTES=""
while [ $# -gt 0 ]; do
    case "$1" in
        --dry-run) DRY_RUN=true ;;
        --notes) NOTES="$2"; shift ;;
        *) echo "Unknown option: $1" >&2; exit 2 ;;
    esac
    shift
done

# Submits a file to Apple's notary service and waits; prints the log and stops if it's rejected.
notarize() {
    local result id
    result=$(xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1) || true
    echo "$result"
    if ! grep -q 'status: Accepted' <<<"$result"; then
        id=$(awk '/^ +id:/ {print $2; exit}' <<<"$result")
        [ -n "$id" ] && xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" || true
        fail "notarization of $(basename "$1") wasn't accepted"
    fi
}

step() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
fail() { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }

VERSION=$(awk '/^ +MARKETING_VERSION:/ {print $2; exit}' project.yml)
BUILD=$(git rev-list --count HEAD)
TAG="v$VERSION"
COMMIT=$(git rev-parse HEAD)
[ -n "$VERSION" ] || fail "couldn't read MARKETING_VERSION from project.yml"

# ---------------------------------------------------------------- checks
step "Lince $VERSION (build $BUILD) from $(git rev-parse --short HEAD)"
if [ -n "$(git status --porcelain)" ]; then
    $DRY_RUN && echo "warning: uncommitted changes (allowed in a dry run)" \
        || fail "uncommitted changes; commit or stash them first"
fi
[ -z "$NOTES" ] || [ -f "$NOTES" ] || fail "notes file not found: $NOTES"
if ! $DRY_RUN; then
    [ "$(git rev-parse --abbrev-ref HEAD)" = main ] || fail "releases are made from main"
    git fetch -q origin main
    [ "$COMMIT" = "$(git rev-parse origin/main)" ] || fail "main isn't pushed (or is behind origin/main)"
    gh api "repos/$REPO/releases/tags/$TAG" >/dev/null 2>&1 && fail "release $TAG already exists; bump MARKETING_VERSION"
    [ "$(gh api user -q .login)" = pantulis ] || fail "gh isn't using the pantulis account (gh auth switch -u pantulis)"
fi

# ---------------------------------------------------------------- build
OUT="$ROOT/build/release/$VERSION"
rm -rf "$OUT"
mkdir -p "$OUT/updates"
ARCHIVE="$OUT/Lince.xcarchive"
APP="$OUT/export/Lince.app"
DMG="$OUT/updates/Lince-$VERSION.dmg"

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
if $DRY_RUN; then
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
if $DRY_RUN; then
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
    --download-url-prefix "https://github.com/$REPO/releases/download/$TAG/" \
    --full-release-notes-url "https://github.com/$REPO/releases/tag/$TAG" \
    --link "https://github.com/$REPO" \
    -o "$OUT/updates/appcast.xml" \
    "$OUT/updates"
grep -q 'sparkle:edSignature=' "$OUT/updates/appcast.xml" || fail "appcast has no EdDSA signature"
grep -q "<sparkle:version>$BUILD</sparkle:version>" "$OUT/updates/appcast.xml" || fail "appcast doesn't list build $BUILD"

if $DRY_RUN; then
    step "Dry run finished"
    echo "App:     $APP"
    echo "DMG:     $DMG"
    echo "Appcast: $OUT/updates/appcast.xml"
    exit 0
fi

# ---------------------------------------------------------------- publish
step "Publish $TAG on GitHub"
notes_args=(--generate-notes)
[ -n "$NOTES" ] && notes_args=(--notes-file "$NOTES")
gh release create "$TAG" --repo "$REPO" --target "$COMMIT" --title "Lince $VERSION" \
    "${notes_args[@]}" "$DMG" "$OUT/updates/appcast.xml"

step "Check the published feed"
sleep 3
feed=$(curl -fsSL "https://github.com/$REPO/releases/latest/download/appcast.xml") || fail "latest appcast isn't downloadable"
grep -q "<sparkle:version>$BUILD</sparkle:version>" <<<"$feed" || fail "latest appcast doesn't list build $BUILD"
echo "Released Lince $VERSION (build $BUILD): https://github.com/$REPO/releases/tag/$TAG"
