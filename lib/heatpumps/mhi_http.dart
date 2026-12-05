/// Minimal HTTP/1.1 POST over a plain TCP socket for the Mitsubishi Heavy WF-RAC module (t372u).
///
/// Why not package:http: the module is a small embedded server. A request through dart:io's
/// HttpClient (chunked / keep-alive pooling / `charset` added to Content-Type / `Accept-Encoding:
/// gzip`, headers sent in several segments) did not get a usable answer on a real unit while
/// PowerShell's Invoke-WebRequest did. Here the request is written in ONE piece with an explicit
/// Content-Length, no chunking, no compression, and the reply is read tolerantly (status line,
/// Content-Length / chunked / until the JSON object is complete / until the peer closes).
/// Every failure carries a short trace (connect time, bytes sent / received, a preview of what came
/// back) so the technical details show what really happened.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../drivers/driver.dart';

class MhiHttpReply {
  MhiHttpReply(this.status, this.body, this.trace);
  final int status;
  final String body;
  final String trace;
}

/// `variant` 0: Host, User-Agent, Content-Type, Content-Length, Connection: close.
/// `variant` 1: only Host, Content-Type, Content-Length – what PowerShell sends, nothing else.
List<int> mhiRequestBytes(String host, int port, String path, String body, {int variant = 0}) {
  final payload = utf8.encode(body);
  final head = StringBuffer()
    ..write('POST $path HTTP/1.1\r\n')
    ..write('Host: $host:$port\r\n');
  if (variant == 0) head.write('User-Agent: Molaplan\r\n');
  head
    ..write('Content-Type: application/json\r\n')
    ..write('Content-Length: ${payload.length}\r\n');
  if (variant == 0) head.write('Connection: close\r\n');
  head.write('\r\n');
  return [...ascii.encode(head.toString()), ...payload];
}

/// True when [s] holds one complete top-level JSON object (braces balanced outside strings).
bool mhiJsonComplete(String s) {
  var depth = 0, started = false, inStr = false, esc = false;
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (inStr) {
      if (esc) {
        esc = false;
      } else if (c == 0x5C) {
        esc = true;
      } else if (c == 0x22) {
        inStr = false;
      }
      continue;
    }
    if (c == 0x22) {
      inStr = true;
    } else if (c == 0x7B) {
      depth++;
      started = true;
    } else if (c == 0x7D) {
      depth--;
      if (started && depth == 0) return true;
    }
  }
  return false;
}

int _headerEnd(List<int> b, [int from = 0]) {
  for (var i = from; i + 3 < b.length; i++) {
    if (b[i] == 13 && b[i + 1] == 10 && b[i + 2] == 13 && b[i + 3] == 10) return i + 4;
  }
  for (var i = from; i + 1 < b.length; i++) {
    if (b[i] == 10 && b[i + 1] == 10) return i + 2;
  }
  return -1;
}

/// Decodes a chunked body; null while incomplete (or null-terminated tolerant at [final]).
List<int>? _dechunk(List<int> b, {bool last = false}) {
  final out = <int>[];
  var i = 0;
  while (true) {
    var e = i;
    while (e < b.length && b[e] != 10) {
      e++;
    }
    if (e >= b.length) return last ? out : null;
    final line = ascii.decode(b.sublist(i, e), allowInvalid: true).trim().split(';').first;
    final n = int.tryParse(line, radix: 16);
    if (n == null) return last ? out : null;
    if (n == 0) return out;
    final start = e + 1;
    if (start + n > b.length) {
      if (last) out.addAll(b.sublist(start));
      return last ? out : null;
    }
    out.addAll(b.sublist(start, start + n));
    i = start + n;
    while (i < b.length && (b[i] == 13 || b[i] == 10)) {
      i++;
    }
  }
}

class MhiParsed {
  MhiParsed(this.status, this.body);
  final int status;
  final String body;
}

/// A complete reply in [b], or null while more bytes are needed. [closed]: the peer has closed.
MhiParsed? mhiParseHttp(List<int> b, {bool closed = false}) {
  if (b.isEmpty) return null;
  final he = _headerEnd(b);
  if (he < 0) {
    // No HTTP framing at all: a bare JSON object.
    final t = utf8.decode(b, allowMalformed: true);
    if (t.trimLeft().startsWith('{') && (closed || mhiJsonComplete(t))) return MhiParsed(200, t);
    return closed ? MhiParsed(0, t) : null;
  }
  final head = ascii.decode(b.sublist(0, he), allowInvalid: true);
  final lines = head.split(RegExp(r'\r?\n'));
  final status = int.tryParse(RegExp(r'^HTTP/\d(?:\.\d)?\s+(\d{3})').firstMatch(lines.first)?.group(1) ?? '') ?? 0;
  var contentLength = -1;
  var chunked = false;
  for (final l in lines.skip(1)) {
    final i = l.indexOf(':');
    if (i < 0) continue;
    final k = l.substring(0, i).trim().toLowerCase();
    final v = l.substring(i + 1).trim().toLowerCase();
    if (k == 'content-length') contentLength = int.tryParse(v) ?? -1;
    if (k == 'transfer-encoding' && v.contains('chunked')) chunked = true;
  }
  final raw = b.sublist(he);
  if (chunked) {
    final d = _dechunk(raw, last: closed);
    return d == null ? null : MhiParsed(status, utf8.decode(d, allowMalformed: true));
  }
  if (contentLength >= 0) {
    if (raw.length >= contentLength) {
      return MhiParsed(status, utf8.decode(raw.sublist(0, contentLength), allowMalformed: true));
    }
    return closed ? MhiParsed(status, utf8.decode(raw, allowMalformed: true)) : null;
  }
  final t = utf8.decode(raw, allowMalformed: true);
  if (closed || (t.trimLeft().startsWith('{') && mhiJsonComplete(t))) return MhiParsed(status, t);
  return null;
}

String _preview(List<int> b) {
  if (b.isEmpty) return '';
  final s = String.fromCharCodes(b.take(160).map((c) => c >= 32 && c < 127 ? c : (c == 10 || c == 13 ? 46 : 63)));
  return b.length > 160 ? '$s…' : s;
}

/// One POST. Throws [SocketException]-based [DriverException] ('MHI: …', counted as "not reached")
/// when nothing connects, and [DeviceNoUsableReply] when the module took the connection but sent
/// nothing usable. [connect] is a test hook.
Future<MhiHttpReply> mhiHttpPost(
  String host,
  int port,
  String path,
  String body, {
  int variant = 0,
  Duration connectTimeout = const Duration(seconds: 6),
  Duration replyTimeout = const Duration(seconds: 10),
}) async {
  final sw = Stopwatch()..start();
  final where = 'http://$host:$port$path';
  Socket socket;
  try {
    socket = await Socket.connect(host, port, timeout: connectTimeout);
  } catch (e) {
    throw DriverException('MHI: $e ($where, connect, ${sw.elapsedMilliseconds} ms)');
  }
  final connectMs = sw.elapsedMilliseconds;
  socket.setOption(SocketOption.tcpNoDelay, true);
  final req = mhiRequestBytes(host, port, path, body, variant: variant);
  final buf = BytesBuilder(copy: false);
  final done = Completer<MhiParsed>();
  String trace(String end) =>
      '$where · ${variant == 0 ? 'full headers' : 'minimal headers'} · connect $connectMs ms · sent ${req.length} B · received ${buf.length} B · $end'
      '${buf.length > 0 ? ' · got: ${_preview(buf.toBytes())}' : ''}';
  late StreamSubscription<Uint8List> sub;
  Timer? timer;
  void fail(String why) {
    if (done.isCompleted) return;
    done.completeError(
      DeviceNoUsableReply(
        '${dtx('Laitteeseen saatiin yhteys (portti $port auki), mutta se ei lähettänyt luettavaa vastausta', 'Connected to the device (port $port is open), but it did not send a readable reply')}: ${trace(why)}',
      ),
    );
  }

  sub = socket.listen(
    (d) {
      buf.add(d);
      final p = mhiParseHttp(buf.toBytes());
      if (p != null && !done.isCompleted) done.complete(p);
    },
    onError: (Object e) => fail('error ${e.toString().replaceAll('\n', ' ')} after ${sw.elapsedMilliseconds} ms'),
    onDone: () {
      if (done.isCompleted) return;
      final p = mhiParseHttp(buf.toBytes(), closed: true);
      if (p != null && p.body.trim().isNotEmpty) {
        done.complete(p);
      } else {
        fail('peer closed after ${sw.elapsedMilliseconds} ms');
      }
    },
    cancelOnError: true,
  );
  timer = Timer(replyTimeout, () => fail('no complete reply within ${replyTimeout.inMilliseconds} ms'));
  try {
    socket.add(req);
    await socket.flush();
    final p = await done.future;
    return MhiHttpReply(p.status, p.body, trace('ok in ${sw.elapsedMilliseconds} ms, HTTP ${p.status}'));
  } on SocketException catch (e) {
    throw DeviceNoUsableReply(
      '${dtx('Laitteeseen saatiin yhteys, mutta lähetys epäonnistui', 'Connected, but sending failed')}: ${trace('send error $e')}',
    );
  } finally {
    timer.cancel();
    await sub.cancel();
    socket.destroy();
  }
}
