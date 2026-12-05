// R760 (t361u): the installed web app (iPhone home-screen app, PWA) picks up a new release by itself.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final js = File('web/flutter_bootstrap.js').readAsStringSync();

  test('the bootstrap checks for a new service worker on start, resume and periodically', () {
    expect(js, contains('r.update()'));
    expect(js, contains("addEventListener('visibilitychange'"));
    expect(js, contains('setInterval(check, 30 * 60 * 1000)'));
  });

  test('a new version taking over reloads in the background or after an Update prompt; first install is ignored', () {
    expect(js, contains("addEventListener('controllerchange'"));
    expect(js, contains('hadController'));
    expect(js, contains("document.visibilityState === 'hidden'"));
    expect(js, contains('location.reload()'));
    expect(js, contains('molaplan-update'));
  });

  test('the service worker is checked fresh: sw.js and the shell files are served with no-cache', () {
    final headers = File('tool/web/_headers').readAsStringSync();
    for (final p in ['/sw.js', '/app/main.dart.js', '/app/flutter_bootstrap.js', '/app/index.html']) {
      expect(RegExp('^${RegExp.escape(p)}\\n(\\s+.*\\n)*?\\s+Cache-Control: no-cache', multiLine: true).hasMatch(headers), isTrue, reason: p);
    }
  });
}
