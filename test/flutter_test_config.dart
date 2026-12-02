import 'dart:async';

import 'package:molaplan/ui/dash_pages.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  // The one-time "Valitse ulkoasu" prompt would sit on top of every home-page test.
  lookPromptEnabled = false;
  await testMain();
}
