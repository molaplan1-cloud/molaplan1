/// MPL-41 (R803): Web Push for the installed web app (iPhone home-screen app, desktop browsers).
library;

export 'web_push_stub.dart' if (dart.library.js_interop) 'web_push_web.dart';
