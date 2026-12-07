import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';

MqttClient makeWsClient(String url, String clientId) {
  final c = MqttServerClient.withPort(url, clientId, 443)
    ..useWebSocket = true
    ..websocketProtocols = const ['mqtt'];
  return c;
}
