#!/bin/sh
# Assembles the unpacked browser extensions into BrowserExtensions/dist/{chrome,firefox,safari}
# by combining the shared sources with each browser's manifest and background entry.
# dist/ is generated (git-ignored). The app bundle ships dist/* as Resources/BrowserExtensions/*.
#
# Usage: BrowserExtensions/build-extensions.sh [--check]
#   --check  also runs `node --check` on every script and validates every manifest (requires node)
set -eu

ROOT="$(cd "$(dirname "$0")" && pwd)"
DIST="$ROOT/dist"
CHECK=0
[ "${1:-}" = "--check" ] && CHECK=1

rm -rf "$DIST"
for browser in chrome firefox safari; do
    out="$DIST/$browser"
    mkdir -p "$out/icons"
    cp "$ROOT"/shared/*.js "$ROOT"/shared/*.html "$ROOT"/shared/*.css "$out/"
    cp "$ROOT"/shared/icons/*.png "$out/icons/"
    cp "$ROOT/$browser/manifest.json" "$ROOT/$browser/background.js" "$out/"
    echo "built $out"
done

if [ "$CHECK" -eq 1 ]; then
    command -v node >/dev/null 2>&1 || { echo "node not found; skipping checks" >&2; exit 0; }
    for js in "$DIST"/*/*.js; do
        node --check "$js"
    done
    for manifest in "$DIST"/*/manifest.json; do
        node -e 'const fs=require("fs");const p=process.argv[1];const m=JSON.parse(fs.readFileSync(p,"utf8"));
          const dir=require("path").dirname(p);
          const files=[].concat(m.background&&m.background.scripts||[], m.background&&m.background.service_worker||[],
            (m.content_scripts||[]).flatMap(c=>c.js||[]), m.action&&m.action.default_popup||[], m.options_ui&&m.options_ui.page||[],
            Object.values(m.icons||{}));
          for (const f of files) if (!fs.existsSync(require("path").join(dir,f))) { console.error(p+": missing "+f); process.exit(1); }' "$manifest"
    done
    echo "checks passed"
fi
