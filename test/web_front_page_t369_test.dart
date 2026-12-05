// R774–R778 (t369u): molaplan.com/ is the front page (turnkey package), the web app lives at /app/;
// installed apps, signed-in browsers and old links keep reaching the app.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:molaplan/sharing/tile_links.dart';

void main() {
  final page = File('web-site/esittely/index.html').readAsStringSync();
  final js = File('web-site/esittely/etusivu.js').readAsStringSync();
  final headers = File('tool/web/_headers').readAsStringSync();
  final sw = File('tool/web/sw.template.js').readAsStringSync();
  final build = File('tool/web/build_web.sh').readAsStringSync();

  group('front page content', () {
    test('headline, three benefits, package list, three steps, offer button', () {
      expect(page, contains('<h1>'));
      expect('<h1>'.allMatches(page).length, 1);
      expect(page, contains('avaimet käteen'));
      expect(RegExp(r'<div class="card">').allMatches(page).length, 3);
      expect(RegExp(r'<ol class="steps">[\s\S]*?</ol>').firstMatch(page)!.group(0)!.split('<li>').length - 1, 3);
      for (final s in ['Yhteydenotto', 'Asennus', 'Valmis paneeli']) {
        expect(page, contains(s));
      }
      expect(page, contains('href="/tilaa/"'), reason: 'contact goes through the existing order-request form');
      expect(page, contains('href="/app/"'), reason: 'people who already use the app can still get in');
    });

    test('no prices, no customer names, no private setup, no invented contact details', () {
      final text = page.toLowerCase();
      expect(RegExp(r'\d\s*(€|eur|euro)|€\s*\d|alkaen|hinta ').hasMatch(text), isFalse, reason: 'no invented prices');
      for (final n in ['suomen messut', 'ct huolto', 'kotselainen', 'enn ']) {
        expect(text, isNot(contains(n)));
      }
      expect(RegExp(r'[\w.+-]+@[\w-]+\.[a-z]{2,}').hasMatch(page), isFalse, reason: 'no hard-coded e-mail');
      expect(RegExp(r'(\+358|tel:|\b0\d{1,2}[ -]?\d{5,})').hasMatch(page), isFalse, reason: 'no phone number');
      for (final t in ['mqtt', 'modbus', 'home assistant', 'shelly', 'esp32']) {
        expect(text, isNot(contains(t)), reason: 'the customer does not need the technology');
      }
    });

    test('contact address is only what the shop already publishes (no hard-coded address)', () {
      final c = File('web-site/esittely/etusivu-yhteys.js').readAsStringSync();
      expect(c, contains('shop_public_info'));
      expect(RegExp(r'[\w.+-]+@[\w-]+\.[a-z]{2,}').hasMatch(c.replaceAll("'@'", '')), isFalse);
    });

    test('the forwarding script is small, external and never touches /esittely/', () {
      expect(js, contains("path.indexOf('/esittely') === 0"));
      expect(js.length, lessThan(4000));
    });

    test('the page is its own document: no inline script (strict CSP), no manifest (not installable)', () {
      expect(RegExp(r'<script(?![^>]*\bsrc=)[^>]*>').hasMatch(page), isFalse);
      expect(page, isNot(contains('rel="manifest"')));
      expect(page, contains('<script src="/etusivu.js"></script>'), reason: 'forwarding runs before the page is shown');
    });
  });

  group('app moved to /app/', () {
    test('build: base href /app/, version.json + sw.js + manifest at the root, old root paths rewritten', () {
      expect(build, contains('--base-href /app/'));
      expect(build, contains('cp "\$out/app/version.json" "\$out/version.json"'));
      expect(build, contains('make_sw.py "\$out"'));
      for (final r in ['/assets/* /app/assets/:splat 200', '/canvaskit/* /app/canvaskit/:splat 200', '/main.dart.js /app/main.dart.js 200']) {
        expect(build, contains(r));
      }
      expect(build, contains('/en/order /tilaa/?lang=en 302'));
      expect(build, contains('cp web-site/esittely/index.html "\$out/index.html"'));
    });

    test('manifest keeps the installed app\'s id, starts at /app/ and keeps scope /', () {
      final m = jsonDecode(File('web/manifest.json').readAsStringSync()) as Map;
      expect(m['id'], '/');
      expect(m['start_url'], '/app/');
      expect(m['scope'], '/');
      for (final i in m['icons'] as List) {
        expect((i as Map)['src'], startsWith('/app/icons/'));
      }
    });

    test('one service worker: /sw.js with scope /, answers only for /app/ files', () {
      final b = File('web/flutter_bootstrap.js').readAsStringSync();
      expect(b, contains("register('/sw.js', { scope: '/' })"));
      expect(sw, contains("const SHELL = '/app/';"));
      expect(sw, contains("url.pathname !== SHELL && url.pathname !== '/app/index.html'"));
      expect(RegExp(r"APP_FILES = new Set\(\[[^\]]*'/(main|index|flutter|manifest)").hasMatch(sw), isFalse, reason: 'no root app files');
      for (final p in ['/app/assets/', '/app/canvaskit/', '/app/icons/']) {
        expect(sw, contains("'$p'"));
      }
    });

    test('headers: / and /esittely/ strict CSP without unsafe-inline scripts, /app/ app CSP, sw.js and version files no-cache', () {
      String rule(String p) => RegExp('^${RegExp.escape(p)}\\n((?:\\s+.*\\n)+)', multiLine: true).firstMatch(headers)!.group(1)!;
      for (final p in ['/', '/index.html', '/esittely/*']) {
        final r = rule(p);
        expect(r, contains("script-src 'self';"), reason: p);
        expect(r, isNot(contains('wasm-unsafe-eval')), reason: p);
        expect(r, contains('Cache-Control: no-cache'), reason: p);
      }
      for (final p in ['/app/', '/app/index.html']) {
        expect(rule(p), contains("script-src 'self' 'wasm-unsafe-eval'"), reason: p);
      }
      for (final p in ['/sw.js', '/version.json', '/app/version.json', '/manifest.json', '/app/manifest.json', '/app/main.dart.js', '/app/flutter_bootstrap.js']) {
        expect(rule(p), contains('Cache-Control: no-cache'), reason: p);
      }
    });

    test('new tile links point at /app/, old ones (/?tile=) still parse', () {
      expect(webOpenLink('t1'), 'https://molaplan.com/app/?tile=t1');
      expect(WebLaunch.parse(Uri.parse('https://molaplan.com/?tile=t1')), isA<TileOpenLaunch>());
      expect(WebLaunch.parse(Uri.parse('https://molaplan.com/app/?tile=t1')), isA<TileOpenLaunch>());
    });

    test('robots/sitemap: app not indexed, front page is', () {
      expect(File('web/robots.txt').readAsStringSync(), contains('Disallow: /app/'));
      expect(File('web/sitemap.xml').readAsStringSync(), contains('<loc>https://molaplan.com/</loc>'));
      expect(File('web/sitemap.xml').readAsStringSync(), isNot(contains('/esittely/')));
    });
  });

  group('forwarding rules (etusivu.js, run in node)', () {
    late bool haveNode;
    setUpAll(() async {
      try {
        haveNode = (await Process.run('node', ['--version'])).exitCode == 0;
      } catch (_) {
        haveNode = false;
      }
    });

    Future<String?> decide(String path, {String search = '', String hash = '', bool standalone = false, bool data = false}) async {
      final script = '''
        const {decide} = require('./web-site/esittely/etusivu.js');
        const r = decide({pathname:${jsonEncode(path)}, search:${jsonEncode(search)}, hash:${jsonEncode(hash)}}, {standalone:$standalone, hasAppData:$data});
        console.log(JSON.stringify(r));
      ''';
      final p = await Process.run('node', ['-e', script]);
      expect(p.exitCode, 0, reason: '${p.stderr}');
      return jsonDecode((p.stdout as String).trim()) as String?;
    }

    test('a new visitor stays on the front page', () async {
      if (!haveNode) return;
      expect(await decide('/'), isNull);
      expect(await decide('/', search: '?utm_source=x&fbclid=1'), isNull);
      expect(await decide('/', hash: '#paketti'), isNull);
    });

    test('installed home-screen app (starts at /) and browsers with Molaplan data go to /app/', () async {
      if (!haveNode) return;
      expect(await decide('/', standalone: true), '/app/');
      expect(await decide('/', data: true), '/app/');
      expect(await decide('/index.html', standalone: true), '/app/');
    });

    test('old deep links keep their query and hash', () async {
      if (!haveNode) return;
      expect(await decide('/', search: '?tile=t1'), '/app/?tile=t1');
      expect(await decide('/', search: '?view=ab&name=X'), '/app/?view=ab&name=X');
      expect(await decide('/', search: '?price=FI&vat=25'), '/app/?price=FI&vat=25');
      expect(await decide('/', search: '?run=a1'), '/app/?run=a1');
      expect(await decide('/', search: '?ff=dash'), '/app/?ff=dash');
      expect(await decide('/', hash: '#/settings'), '/app/#/settings');
      expect(await decide('/', hash: '#access_token=a&type=recovery'), '/app/#access_token=a&type=recovery');
      expect(await decide('/e/abc', search: '?x=1'), '/app/?x=1');
      expect(await decide('/asentaja/MPL-K7Q-M2X'), '/app/');
    });

    test('/esittely/ and /?info=1 always show the page', () async {
      if (!haveNode) return;
      expect(await decide('/esittely/', standalone: true, data: true), isNull);
      expect(await decide('/', search: '?info=1', standalone: true), isNull);
    });
  });
}
