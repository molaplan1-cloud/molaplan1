import 'package:flutter_test/flutter_test.dart';
import 'package:molaplan/templates/device_templates.dart';

void main() {
  group('MQTT add wizard transport settings', () {
    for (final templateId in ['mqtt', 'heatpump_mqtt']) {
      test('$templateId exposes transport and editable port fields', () {
        final template = templateById(templateId)!;
        expect(template.inputs.any((f) => f.key == 'transport'), isTrue);
        expect(template.inputs.any((f) => f.key == 'port'), isTrue);
      });

      test('$templateId stores the selected transport and port for the driver', () {
        final template = templateById(templateId)!;
        final input = <String, dynamic>{
          'address': '192.168.1.12',
          'transport': 'tls',
          'port': '9883',
          'stateTopic': 'device/state',
          'base': 'heatpump',
        };
        final connection = template.build(input, 'fi').connections.single;
        expect(connection.settings['host'], '192.168.1.12');
        expect(connection.settings['port'], 9883);
        expect(connection.settings['tls'], isTrue);
        expect(connection.settings['websocket'], isNull);
      });
    }

    test('plain TCP defaults to 1883 and keeps legacy-compatible settings', () {
      expect(
        mqttWizardSettings(address: '192.168.1.12', transport: 'tcp', port: null),
        {'host': '192.168.1.12', 'port': 1883},
      );
    });

    test('TLS defaults to 8883 and writes the driver TLS flag', () {
      expect(
        mqttWizardSettings(address: '192.168.1.12', transport: 'tls', port: null),
        {'host': '192.168.1.12', 'port': 8883, 'tls': true},
      );
    });

    test('WebSocket requires a user port and writes the driver WebSocket flag', () {
      expect(
        () => mqttWizardSettings(address: '192.168.1.12', transport: 'websocket', port: null),
        throwsFormatException,
      );
      expect(
        mqttWizardSettings(address: '192.168.1.12', transport: 'websocket', port: '9001'),
        {'host': '192.168.1.12', 'port': 9001, 'websocket': true},
      );
    });

    test('entered ports override TCP and TLS defaults', () {
      expect(mqttWizardSettings(address: 'broker', transport: 'tcp', port: '2883')['port'], 2883);
      expect(mqttWizardSettings(address: 'broker', transport: 'tls', port: '9883')['port'], 9883);
    });
  });
}
