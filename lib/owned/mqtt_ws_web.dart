import 'package:mqtt_client/mqtt_browser_client.dart';
import 'package:mqtt_client/mqtt_client.dart';

MqttClient makeWsClient(String url, String clientId) {
  final c = MqttBrowserClient.withPort(url, clientId, 443)..websocketProtocols = const ['mqtt'];
  return c;
}
