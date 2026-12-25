import 'dart:async';
import 'dart:convert';
import 'dart:io';

const protocolVersion = 1;
const defaultPort = 45820;
const _maxBytes = 4096;
const _timeout = Duration(seconds: 8);

class PeerInfo {
  const PeerInfo(this.name, this.platform, [this.address = '']);
  final String name;
  final String platform;
  final String address;
}

List<int> _encode(PeerInfo p) => utf8.encode('${jsonEncode({
      'type': 'hello',
      'version': protocolVersion,
      'name': p.name,
      'platform': p.platform,
    })}\n');

Future<PeerInfo> _readHello(Socket socket, String address) async {
  final bytes = <int>[];
  await for (final chunk in socket.timeout(_timeout)) {
    bytes.addAll(chunk);
    if (bytes.length > _maxBytes) {
      throw const FormatException('Message too large');
    }
    final end = bytes.indexOf(10);
    if (end < 0) continue;
    final data = jsonDecode(utf8.decode(bytes.sublist(0, end)));
    if (data
        case {
          'type': 'hello',
          'version': protocolVersion,
          'name': String name,
          'platform': String platform,
        }) {
      return PeerInfo(name, platform, address);
    }
    throw const FormatException('Invalid hello');
  }
  throw const FormatException('Connection closed');
}

class HelloServer {
  ServerSocket? _server;
  int get port => _server?.port ?? 0;

  Future<void> start({
    required PeerInfo self,
    required void Function(PeerInfo) onPeer,
    int port = defaultPort,
  }) async {
    _server = await ServerSocket.bind(InternetAddress.anyIPv4, port);
    _server!.listen((socket) async {
      try {
        final peer = await _readHello(socket, socket.remoteAddress.address);
        socket.add(_encode(self));
        await socket.flush();
        await socket.close();
        onPeer(peer);
      } catch (_) {
        // Bad or broken clients are dropped.
      } finally {
        socket.destroy();
      }
    });
  }

  Future<void> stop() async => _server?.close();
}

Future<PeerInfo> sayHello(String host, PeerInfo self,
    {int port = defaultPort}) async {
  final socket = await Socket.connect(host, port, timeout: _timeout);
  try {
    socket.add(_encode(self));
    await socket.flush();
    return await _readHello(socket, host);
  } finally {
    socket.destroy();
  }
}

Future<List<String>> localAddresses() async {
  final list = await NetworkInterface.list(type: InternetAddressType.IPv4);
  return [for (final i in list) ...i.addresses.map((a) => a.address)];
}
