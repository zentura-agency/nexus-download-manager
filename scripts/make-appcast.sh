#!/usr/bin/env bash
# Writes dist/release/appcast.xml: the Sparkle update feed installed copies read from the newest
# GitHub release (https://github.com/<repo>/releases/latest/download/appcast.xml).
#
#   scripts/make-appcast.sh [tag]        tag of the GitHub release (default: v<VERSION>)
#
# The release ZIP is signed with the Ed25519 update key (private key file, never in the repository:
# NEXUS_SPARKLE_PRIVATE_KEY_FILE, default ~/.nexus-release/sparkle_ed25519_private.key), and the
# signature is checked against the public key in scripts/release.config before the feed is written.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=release.config
. "$ROOT/scripts/release.config"
RELEASE="$ROOT/dist/release"
ZIP="$RELEASE/NexusDownloadManager-ARM64.zip"
KEY="${NEXUS_SPARKLE_PRIVATE_KEY_FILE:-$HOME/.nexus-release/sparkle_ed25519_private.key}"
SIGN="$ROOT/.build/artifacts/sparkle/Sparkle/bin/sign_update"
TAG="${1:-v$(tr -d '[:space:]' < "$ROOT/VERSION")}"
die() { echo "make-appcast: $*" >&2; exit 1; }

[ -f "$ZIP" ] || die "no $ZIP (run scripts/build-release.sh first)"
[ -f "$KEY" ] || die "no update signing key at $KEY (see docs/BUILD_AND_RELEASE.md, Updates)"
[ -x "$SIGN" ] || die "Sparkle's sign_update not found (run swift build once)"
[ "$(stat -f %Lp "$KEY")" = "600" ] || die "$KEY must be readable by you only (chmod 600)"

WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
unzip -p "$ZIP" "NexusDownloadManager.app/Contents/Info.plist" > "$WORK/Info.plist" || die "the ZIP has no NexusDownloadManager.app"
SHORT="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$WORK/Info.plist")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$WORK/Info.plist")"
MINOS="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$WORK/Info.plist" 2>/dev/null || echo 14.0)"
FEED_IN_APP="$(/usr/libexec/PlistBuddy -c 'Print :SUFeedURL' "$WORK/Info.plist" 2>/dev/null || true)"
[ "$FEED_IN_APP" = "$NEXUS_SPARKLE_FEED_URL" ] || die "the app's SUFeedURL ($FEED_IN_APP) isn't $NEXUS_SPARKLE_FEED_URL"

SIGNATURE_ATTRS="$("$SIGN" --ed-key-file "$KEY" "$ZIP")"
SIG="$(sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p' <<<"$SIGNATURE_ATTRS")"
LEN="$(sed -n 's/.*length="\([0-9]*\)".*/\1/p' <<<"$SIGNATURE_ATTRS")"
[ -n "$SIG" ] && [ "$LEN" = "$(stat -f %z "$ZIP")" ] || die "sign_update gave no usable signature"

# The signature must verify with the public key every installed copy has.
swift - "$NEXUS_SPARKLE_PUBLIC_KEY" "$ZIP" "$SIG" <<'SWIFT' || die "the signature doesn't verify with the public key in scripts/release.config"
import CryptoKit
import Foundation
let a = CommandLine.arguments
let key = try Curve25519.Signing.PublicKey(rawRepresentation: Data(base64Encoded: a[1])!)
let ok = key.isValidSignature(Data(base64Encoded: a[3])!, for: try Data(contentsOf: URL(fileURLWithPath: a[2])))
if !ok { exit(1) }
SWIFT

# The converter goes to a file first: bash 3.2 (macOS) misreads a heredoc inside $( ) that contains backticks.
cat > "$WORK/notes.py" <<'PY'
import html, re, sys
try:
    text = open(sys.argv[1], encoding="utf-8").read()
except OSError:
    text = ""
def inline(s):
    s = html.escape(s, quote=True)
    s = re.sub(r"`([^`]+)`", r"<code>\1</code>", s)
    s = re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", s)
    return re.sub(r"\[([^\]]+)\]\((https://[^)\s]+)\)", r'<a href="\2">\1</a>', s)
out, levels = [], []          # indents of the open lists; each has an open <li>
def close_lists():
    while levels:
        out.append("</li></ul>"); levels.pop()
for line in text.splitlines():
    s = line.rstrip()
    item = s.lstrip()
    if item.startswith(("- ", "* ")):
        indent = len(s) - len(item)
        if not levels or indent > levels[-1]:
            out.append("<ul>"); levels.append(indent)      # a nested list stays inside its parent item
        else:
            while len(levels) > 1 and indent < levels[-1]:
                out.append("</li></ul>"); levels.pop()
            out.append("</li>")
        out.append("<li>" + inline(item[2:])); continue
    close_lists()
    m = re.match(r"^(#{1,4})\s+(.*)", s)
    if m:
        level = min(len(m.group(1)) + 1, 4)
        out.append(f"<h{level}>{inline(m.group(2))}</h{level}>")
    elif s:
        out.append("<p>" + inline(s) + "</p>")
close_lists()
print("\n".join(out).replace("]]>", "]]&gt;"))
PY
NOTES_HTML="$(python3 -I "$WORK/notes.py" "$RELEASE/RELEASE_NOTES.md")"

URL="https://github.com/${NEXUS_GITHUB_REPO}/releases/download/${TAG}/NexusDownloadManager-ARM64.zip"
cat > "$RELEASE/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:dc="http://purl.org/dc/elements/1.1/">
  <channel>
    <title>Nexus Download Manager</title>
    <link>https://github.com/${NEXUS_GITHUB_REPO}/releases</link>
    <description>Updates for Nexus Download Manager</description>
    <language>en</language>
    <item>
      <title>Version ${SHORT} (build ${BUILD})</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>${BUILD}</sparkle:version>
      <sparkle:shortVersionString>${SHORT}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>${MINOS}</sparkle:minimumSystemVersion>
      <sparkle:fullReleaseNotesLink>https://github.com/${NEXUS_GITHUB_REPO}/releases/tag/${TAG}</sparkle:fullReleaseNotesLink>
      <description><![CDATA[
${NOTES_HTML}
      ]]></description>
      <enclosure url="${URL}" sparkle:edSignature="${SIG}" length="${LEN}" type="application/octet-stream"/>
    </item>
  </channel>
</rss>
XML
xmllint --noout "$RELEASE/appcast.xml" 2>/dev/null || die "appcast.xml isn't well-formed XML"
echo "appcast: $RELEASE/appcast.xml (version $SHORT build $BUILD, $LEN bytes, signature verified)"
