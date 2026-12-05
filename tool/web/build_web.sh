#!/bin/bash
# Builds the Molaplan web site for https://molaplan.com (Cloudflare Pages project "molaplan").
#   tool/web/build_web.sh            -> build/web (deploy with tool/web/deploy_web.sh)
# R774 (t369u): the site root is the front page (web-site/esittely: the turnkey package), the web
# app is built for /app/ (--base-href /app/). The shop (web-site/tilaa, another component) is
# copied in as /tilaa when present, so one Pages deployment always carries all of them.
# Kept at the root on purpose: /version.json (Windows / Android update checks), /sw.js (the one
# service worker, scope "/"), /manifest.json, /icons, /favicon.png, robots.txt, sitemap.xml.
set -euo pipefail
cd "$(dirname "$0")/../.."
flutter build web --release --no-web-resources-cdn --no-wasm-dry-run --base-href /app/ "$@"
out=build/web
# Not needed in production (debug symbols, Flutter's deprecated self-unregistering worker).
find "$out" -name '*.symbols' -delete
rm -f "$out/flutter_service_worker.js" "$out/flutter.js.map"
# The app goes to build/web/app; the site root is assembled around it.
rm -rf build/web-app && mv "$out" build/web-app && mkdir -p "$out" && mv build/web-app "$out/app"
cp "$out/app/version.json" "$out/version.json"
cp "$out/app/manifest.json" "$out/manifest.json"
cp "$out/app/favicon.png" "$out/favicon.png"
cp -r "$out/app/icons" "$out/icons"
mv "$out/app/robots.txt" "$out/app/sitemap.xml" "$out/"
cp tool/web/_headers "$out/_headers"
# Old tabs and old cached shells still ask for the app's files at the root (the base href was "/"):
# serve them from /app (rewrites only apply where no file exists at the root path). The shop
# Worker's short English link (molaplan.com/en/order) – Pages has no Worker here.
cat > "$out/_redirects" <<'REDIRECTS'
/en/order /tilaa/?lang=en 302
/en/order/* /tilaa/?lang=en 302
/assets/* /app/assets/:splat 200
/canvaskit/* /app/canvaskit/:splat 200
/main.dart.js /app/main.dart.js 200
/flutter.js /app/flutter.js 200
/flutter_bootstrap.js /app/flutter_bootstrap.js 200
/tile_app.js /app/tile_app.js 200
REDIRECTS
# The order shop (another component, its own files – not edited here): static pages at /tilaa.
tilaa=${TILAA_DIR:-web-site/tilaa}
if [ -d "$tilaa" ]; then
  rm -rf "$out/tilaa" && cp -r "$tilaa" "$out/tilaa"
  python3 tool/web/merge_shop_headers.py "${SHOP_HEADERS:-web-site/shop-worker/headers.txt}" >> "$out/_headers"
fi
# Front page: / (forwards installed apps, signed-in browsers and old deep links to /app/, see
# etusivu.js) and the same page at /esittely/ (never forwards – the link for people who use the app).
rm -rf "$out/esittely" && cp -r web-site/esittely "$out/esittely"
cp web-site/esittely/index.html "$out/index.html"
cp web-site/esittely/etusivu.js web-site/esittely/etusivu-yhteys.js "$out/"
python3 tool/web/make_sw.py "$out"
echo "web build ready: $out ($(du -sh "$out" | cut -f1))"
