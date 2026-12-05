#!/bin/bash
# Uploads a Developer ID Application certificate (.p12) and its password as the
# DEVELOPER_ID_P12 and DEVELOPER_ID_P12_PASSWORD secrets of the "release" environment.
#
#   scripts/upload-signing-cert.sh path/to/DeveloperID.p12
#
# It asks for the password once and checks locally that it opens the file, that the file holds
# a Developer ID Application certificate and its private key, and only then uploads. Both
# secrets come from the same input, so they can't get out of sync. The password never appears
# on a command line. The .p12 file itself is left where it is.
#
# Run it yourself in a terminal: the password prompt needs one. See docs/RELEASING.md.
set -euo pipefail

REPO="${LINCE_REPO:-pantulis/lince}"
# macOS's own openssl (LibreSSL): Keychain Access exports the certificate with RC2-40, which
# OpenSSL 3+ (e.g. Homebrew's) refuses to decrypt even with the right password.
OPENSSL=/usr/bin/openssl

[ $# -eq 1 ] || { echo "usage: $0 path/to/DeveloperID.p12" >&2; exit 2; }
P12="$1"
[ -f "$P12" ] || { echo "No file at $P12" >&2; exit 1; }
# A file in iCloud Drive may be only a placeholder; make sure its contents are local.
brctl download "$P12" 2>/dev/null || true
for _ in $(seq 30); do [ -s "$P12" ] && head -c1 "$P12" >/dev/null 2>&1 && break; sleep 1; done

read -rsp "Password you used when exporting $(basename "$P12"): " P12_PASSWORD; echo
[ -n "$P12_PASSWORD" ] || { echo "Empty password; export again with a password." >&2; exit 1; }
export P12_PASSWORD

# 1. Check the file locally (openssl reads the password from the environment, not argv).
if ! CHECK=$("$OPENSSL" pkcs12 -in "$P12" -passin env:P12_PASSWORD -nokeys -noout 2>&1); then
    echo "✗ openssl couldn't open the file. Nothing was uploaded. It said:"
    echo "$CHECK" | sed 's/^/    /'
    case "$CHECK" in *"Mac verify error"*) echo "  That means the password doesn't match this file.";; esac
    exit 1
fi
SUBJECT=$("$OPENSSL" pkcs12 -in "$P12" -passin env:P12_PASSWORD -nokeys -clcerts 2>/dev/null \
    | "$OPENSSL" x509 -noout -subject 2>/dev/null || true)
echo "✓ Password opens the file: $SUBJECT"
case "$SUBJECT" in
    *"Developer ID Application"*) ;;
    *) echo "✗ Not a Developer ID Application certificate. Nothing was uploaded."; exit 1;;
esac
"$OPENSSL" pkcs12 -in "$P12" -passin env:P12_PASSWORD -nocerts -nodes 2>/dev/null | grep -q "PRIVATE KEY" \
    || { echo "✗ The file has no private key. Export the certificate together with its key. Nothing was uploaded."; exit 1; }
echo "✓ Contains the private key"

# 2. Upload both, from stdin.
base64 -i "$P12" | tr -d '\n' | gh secret set DEVELOPER_ID_P12 --env release --repo "$REPO"
printf '%s' "$P12_PASSWORD" | gh secret set DEVELOPER_ID_P12_PASSWORD --env release --repo "$REPO"
unset P12_PASSWORD
echo "✓ Uploaded DEVELOPER_ID_P12 and DEVELOPER_ID_P12_PASSWORD to $REPO"
