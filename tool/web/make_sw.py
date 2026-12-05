"""Writes build/web/sw.js from tool/web/sw.template.js: precache list + a version hash of the
app files (a new deploy = new cache, the old one is removed on activate). The app lives in
build/web/app (R774); sw.js itself is at the site root so its scope is "/"."""
import hashlib, json, os, sys

out = sys.argv[1]
app = os.path.join(out, 'app')
core = ['/app/', '/app/main.dart.js', '/app/flutter.js', '/app/flutter_bootstrap.js', '/app/manifest.json', '/app/favicon.png',
        '/app/tile_app.js', '/app/icons/Icon-192.png', '/app/icons/Icon-512.png']
for root, _, files in os.walk(os.path.join(app, 'assets')):
    for f in files:
        p = '/app/' + os.path.relpath(os.path.join(root, f), app).replace(os.sep, '/')
        if '/rooms/' in p:  # room pictures are cached when first shown
            continue
        core.append(p)
h = hashlib.sha256()
for root, _, files in sorted(os.walk(app)):
    for f in sorted(files):
        if f in ('sw.js', '_headers', '_redirects'):
            continue
        with open(os.path.join(root, f), 'rb') as fh:
            h.update(f.encode()); h.update(fh.read())
version = h.hexdigest()[:16]
tpl = open(os.path.join(os.path.dirname(__file__), 'sw.template.js')).read()
sw = tpl.replace('__VERSION__', version).replace('__PRECACHE__', json.dumps(sorted(set(core))))
open(os.path.join(out, 'sw.js'), 'w').write(sw)
print('sw.js', version, len(core), 'precached')
