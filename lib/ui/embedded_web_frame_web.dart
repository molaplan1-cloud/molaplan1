import 'dart:ui_web' as ui_web;

import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

final Set<String> _registered = <String>{};

Widget buildEmbeddedWebFrame(String url) {
  final viewType = 'molaplan-iframe-${url.hashCode}';
  if (_registered.add(viewType)) {
    ui_web.platformViewRegistry.registerViewFactory(viewType, (int viewId) {
      final frame = web.HTMLIFrameElement()
        ..src = url
        ..title = 'Molaplan embedded page'
        ..setAttribute('sandbox', 'allow-scripts allow-forms allow-popups')
        ..setAttribute('referrerpolicy', 'no-referrer')
        ..setAttribute('loading', 'lazy')
        ..style.border = '0'
        ..style.width = '100%'
        ..style.height = '100%';
      return frame;
    });
  }
  return HtmlElementView(viewType: viewType);
}
