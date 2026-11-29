// Poop Wars relay: forwards messages between one host phone and its joiners
// inside a 4-letter room. It keeps no data and stores nothing.
//
//   host:  /host?room=CODE   sends {to:id, m} or {m} (to all), gets {from:id, m}, {join:id}, {leave:id}
//   join:  /join?room=CODE   sends m, gets m
import 'dart:async';
import 'dart:convert';
import 'dart:io';

class Room {
  Room(this.host);
  final WebSocket host;
  final peers = <int, WebSocket>{};
  int next = 1;
}

final rooms = <String, Room>{};

Future<void> main() async {
  final port = int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080;
  final server = await HttpServer.bind(Platform.environment['BIND'] ?? InternetAddress.anyIPv4, port);
  print('relay on :$port');
  await for (final req in server) {
    final room = (req.uri.queryParameters['room'] ?? '').toUpperCase();
    if (!WebSocketTransformer.isUpgradeRequest(req)) {
      req.response
        ..statusCode = 200
        ..write('poop wars relay ok, ${rooms.length} rooms');
      await req.response.close();
      continue;
    }
    if (!RegExp(r'^[A-Z0-9]{4,8}$').hasMatch(room)) {
      req.response.statusCode = 400;
      await req.response.close();
      continue;
    }
    if (req.uri.path == '/host') {
      if (rooms.containsKey(room)) {
        req.response.statusCode = 409;
        await req.response.close();
        continue;
      }
      final ws = await WebSocketTransformer.upgrade(req);
      ws.pingInterval = const Duration(seconds: 15);
      _host(room, ws);
    } else if (req.uri.path == '/join') {
      final r = rooms[room];
      if (r == null || r.peers.length >= 7) {
        req.response.statusCode = 404;
        await req.response.close();
        continue;
      }
      final ws = await WebSocketTransformer.upgrade(req);
      ws.pingInterval = const Duration(seconds: 15);
      _join(r, ws);
    } else {
      req.response.statusCode = 404;
      await req.response.close();
    }
  }
}

void _host(String code, WebSocket ws) {
  final r = Room(ws);
  rooms[code] = r;
  ws.listen((data) {
    if (data is! String || data.length > 64000) return;
    try {
      final m = jsonDecode(data) as Map<String, dynamic>;
      final out = jsonEncode(m['m']);
      final to = (m['to'] as num?)?.toInt();
      if (to != null) {
        r.peers[to]?.add(out);
      } else {
        for (final p in r.peers.values) {
          p.add(out);
        }
      }
    } catch (_) {}
  }, onDone: () {
    rooms.remove(code);
    for (final p in r.peers.values) {
      p.close();
    }
  }, onError: (_) {});
}

void _join(Room r, WebSocket ws) {
  final id = r.next++;
  r.peers[id] = ws;
  r.host.add(jsonEncode({'join': id}));
  ws.listen((data) {
    if (data is! String || data.length > 8000) return;
    try {
      r.host.add('{"from":$id,"m":$data}');
    } catch (_) {}
  }, onDone: () {
    if (r.peers.remove(id) != null) {
      try {
        r.host.add(jsonEncode({'leave': id}));
      } catch (_) {}
    }
  }, onError: (_) {});
}
