/// MPL-41 (R800): give the device its Wi-Fi from the app while the phone or PC is connected to the
/// device's own setup network "Molaplan-XXXX" (password = the setup code on the label).
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

const deviceSetupAddress = 'http://192.168.4.1';

enum WifiSetupResult { ok, wrongCode, notReachable, rejected }

Future<WifiSetupResult> sendWifiToDevice({
  required String setupCode,
  required String ssid,
  required String password,
  http.Client? client,
  String base = deviceSetupAddress,
}) async {
  final c = client ?? http.Client();
  try {
    final r = await c
        .post(
          Uri.parse('$base/api/wifi'),
          headers: {'content-type': 'application/json'},
          body: jsonEncode({'code': setupCode.replaceAll(RegExp(r'\D'), ''), 'ssid': ssid, 'pass': password}),
        )
        .timeout(const Duration(seconds: 10));
    if (r.statusCode == 200) return WifiSetupResult.ok;
    if (r.statusCode == 401) return WifiSetupResult.wrongCode;
    return WifiSetupResult.rejected;
  } catch (_) {
    return WifiSetupResult.notReachable;
  } finally {
    if (client == null) c.close();
  }
}
