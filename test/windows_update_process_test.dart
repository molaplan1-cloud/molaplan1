import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:molaplan/update/windows_update.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'default Windows Process.start launches the updater with paths containing spaces',
    () async {
      final temp = await Directory.systemTemp.createTemp('Molaplan updater launch test ');
      addTearDown(() async {
        if (temp.existsSync()) await temp.delete(recursive: true);
      });

      final installDir = Directory('${temp.path}${Platform.pathSeparator}app folder')..createSync();
      final work = Directory('${temp.path}${Platform.pathSeparator}update work')..createSync();
      final staging = Directory('${work.path}${Platform.pathSeparator}staging files')..createSync();
      final staged = StagedUpdate(
        version: '0.20.51',
        root: staging,
        installDir: installDir,
        work: work,
        needsAdmin: false,
      );

      await launchUpdater(staged, pid: -1, current: '0.20.50');

      final log = File('${work.path}${Platform.pathSeparator}update.log');
      expect(log.readAsStringSync(), contains('updater started (pid '));
      expect(log.readAsStringSync(), contains('waiting for Molaplan pid -1 to exit'));

      // The deliberately empty package makes the updater finish through its normal error path.
      // Wait until it writes a result so this test does not leave a PowerShell child behind.
      final result = File('${work.path}${Platform.pathSeparator}result.json');
      for (var attempt = 0; attempt < 80 && !result.existsSync(); attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(result.existsSync(), isTrue, reason: 'the launched script should progress past startup');
      expect(jsonDecode(result.readAsStringSync()), isA<Map<String, dynamic>>());
      await Future<void>.delayed(const Duration(milliseconds: 500));
    },
    skip: !Platform.isWindows,
    timeout: const Timeout(Duration(seconds: 30)),
  );
}
