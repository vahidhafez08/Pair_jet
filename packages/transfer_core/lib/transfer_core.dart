import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

const protocolVersion = 1;
const defaultPort = 45820;
const _maxLine = 4096;
const _timeout = Duration(minutes: 5);

class PeerInfo {
  const PeerInfo(this.name, this.platform, [this.address = '']);
  final String name, platform, address;
}

class Offer {
  Offer(this.peer, this.file, this.size);
  final PeerInfo peer;
  final String file;
  final int size;
  String path = '', batch = '';
  int count = 1, total = 0;
  void Function()? cancel;
}

class Cancel {
  bool cancelled = false;
  void Function()? _close;
  void cancel() {
    cancelled = true;
    _close?.call();
  }
}

String safePath(String raw) {
  final parts = raw
      .split(RegExp(r'[/\\]'))
      .where((s) => s.isNotEmpty && s != '.' && s != '..')
      .map(safeName)
      .toList();
  if (parts.length > 10) return safeName(raw);
  return parts.join('/');
}

class _Digest implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

class _Reader {
  _Reader(Socket socket) : _it = StreamIterator(socket.timeout(_timeout));
  final StreamIterator<List<int>> _it;
  List<int> _buffer = [];

  Future<void> _fill() async {
    if (!await _it.moveNext()) {
      throw const SocketException('Connection lost');
    }
    _buffer = _it.current;
  }

  Future<Map<String, dynamic>> message() async {
    final line = <int>[];
    while (true) {
      if (_buffer.isEmpty) await _fill();
      final end = _buffer.indexOf(10);
      line.addAll(end < 0 ? _buffer : _buffer.sublist(0, end));
      _buffer = end < 0 ? [] : _buffer.sublist(end + 1);
      if (line.length > _maxLine) throw const FormatException('Too large');
      if (end >= 0) {
        final data = jsonDecode(utf8.decode(line));
        if (data is Map<String, dynamic>) return data;
        throw const FormatException('Invalid message');
      }
    }
  }

  Future<List<int>> bytes(int max) async {
    if (max <= 0) return const [];
    if (_buffer.isEmpty) await _fill();
    final n = _buffer.length < max ? _buffer.length : max;
    final out = _buffer.sublist(0, n);
    _buffer = _buffer.sublist(n);
    return out;
  }
}

Future<void> _send(Socket socket, Map<String, Object> data) {
  socket.add(utf8.encode('${jsonEncode(data)}\n'));
  return socket.flush();
}

Map<String, Object> _hello(PeerInfo p, [String type = 'hello']) => {
      'type': type,
      'version': protocolVersion,
      'name': p.name,
      'platform': p.platform,
    };

PeerInfo _peer(Map<String, dynamic> data, String address) {
  if (data
      case {
        'version': protocolVersion,
        'name': String name,
        'platform': String platform
      }) {
    return PeerInfo(name, platform, address);
  }
  throw const FormatException('Incompatible peer');
}

String safeName(String raw) {
  var name = raw
      .split(RegExp(r'[/\\]'))
      .last
      .replaceAll(RegExp(r'[<>:"|?*\x00-\x1F]'), '_')
      .replaceAll(RegExp(r'[. ]+$'), '');
  if (name.length > 80) name = name.substring(name.length - 80);
  final reserved =
      RegExp(r'^(con|prn|aux|nul|com\d|lpt\d)(\.|$)', caseSensitive: false);
  return name.isEmpty || reserved.hasMatch(name) ? 'file_$name' : name;
}

class HelloServer {
  ServerSocket? _server;
  int _active = 0;
  int get port => _server?.port ?? 0;

  Future<void> start({
    required PeerInfo self,
    required void Function(PeerInfo) onPeer,
    Future<bool> Function(Offer)? onOffer,
    void Function(Offer, int)? onProgress,
    Future<void> Function(Offer, String?)? onResult,
    int port = defaultPort,
  }) async {
    if (_server != null) return;
    _server = await ServerSocket.bind(InternetAddress.anyIPv4, port);
    _server!.listen((socket) async {
      try {
        final address = socket.remoteAddress.address;
        final reader = _Reader(socket);
        final data = await reader.message();
        final peer = _peer(data, address);
        if (data['type'] == 'hello') {
          await _send(socket, _hello(self));
          onPeer(peer);
        } else if (data
            case {'type': 'offer', 'file': String file, 'size': int size}
            when size >= 0 && onOffer != null && _active < 3) {
          _active++;
          final offer = Offer(peer, safeName(file), size)
            ..path = safePath(file)
            ..batch = '${data['batch'] ?? ''}'
            ..count = data['count'] is int ? data['count'] as int : 1
            ..total = data['total'] is int ? data['total'] as int : size
            ..cancel = socket.destroy;
          try {
            final accepted = await onOffer(offer);
            if (!accepted) {
              await _send(socket, {'type': 'reject'});
            } else {
              String? tempPath;
              try {
                tempPath = await _receive(socket, reader, offer, onProgress);
                await onResult?.call(offer, tempPath);
                await _send(socket, {'type': 'done'});
              } catch (_) {
                if (tempPath == null) {
                  await onResult?.call(offer, null);
                }
                rethrow;
              }
            }
          } finally {
            _active--;
          }
        } else {
          await _send(socket, {'type': 'reject'});
        }
        await socket.close();
      } catch (_) {
        // Broken or invalid connections are dropped.
      } finally {
        socket.destroy();
      }
    });
  }

  Future<String> _receive(Socket socket, _Reader reader, Offer offer,
      void Function(Offer, int)? onProgress) async {
    final tempDir = await Directory.systemTemp.createTemp('pairjet_receive_');
    final path =
        '${tempDir.path}${Platform.pathSeparator}${offer.file}';
    final part = File('$path.part');
    final out = await part.open(mode: FileMode.write);
    final digest = _Digest();
    final hash = sha256.startChunkedConversion(digest);
    try {
      await _send(socket, {'type': 'accept'});
      var done = 0;
      final pending = BytesBuilder(copy: false);
      while (done < offer.size) {
        final chunk = await reader.bytes(offer.size - done);
        if (chunk.isEmpty) {
          throw const SocketException('Connection lost during transfer');
        }
        pending.add(chunk);
        hash.add(chunk);
        done += chunk.length;
        if (pending.length >= 1 << 20) {
          await out.writeFrom(pending.takeBytes());
        }
        onProgress?.call(offer, done);
      }
      await out.writeFrom(pending.takeBytes());
      hash.close();
      final receivedHash = (await reader.message())['sha256'];
      if (receivedHash != digest.value.toString()) {
        throw const FormatException('Checksum mismatch');
      }
      await out.flush();
      await out.close();
      await part.rename(path);
      return path;
    } catch (_) {
      try {
        await out.close();
      } catch (_) {}
      if (await part.exists()) await part.delete();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
      rethrow;
    }
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    await server?.close();
  }
}

/// Returns false if the receiver declined or is busy.
Future<bool> sendFile(String host, PeerInfo self, String path, String name,
    {void Function(int sent, int size)? onProgress,
    String batch = '',
    int count = 1,
    int? total,
    Cancel? cancel,
    int port = defaultPort}) async {
  final file = File(path);
  final size = await file.length();
  final socket = await Socket.connect(host, port,
      timeout: const Duration(seconds: 8));
  try {
    cancel?._close = socket.destroy;
    if (cancel?.cancelled ?? false) return false;
    final reader = _Reader(socket);
    await _send(socket, {
      ..._hello(self, 'offer'),
      'file': name,
      'size': size,
      'batch': batch,
      'count': count,
      'total': total ?? size,
    });
    if ((await reader.message())['type'] != 'accept') return false;
    final digest = _Digest();
    final hash = sha256.startChunkedConversion(digest);
    var sent = 0;
    await socket.addStream(file.openRead().map((chunk) {
      hash.add(chunk);
      sent += chunk.length;
      onProgress?.call(sent, size);
      return chunk;
    }));
    hash.close();
    if (sent != size) {
      throw FileSystemException('File changed during transfer', path);
    }
    await _send(socket, {'sha256': digest.value.toString()});
    if ((await reader.message())['type'] != 'done') {
      throw const SocketException('Transfer was not confirmed');
    }
    return true;
  } finally {
    socket.destroy();
  }
}

Future<PeerInfo> sayHello(String host, PeerInfo self,
    {int port = defaultPort}) async {
  final socket = await Socket.connect(host, port,
      timeout: const Duration(seconds: 8));
  try {
    final reader = _Reader(socket);
    await _send(socket, _hello(self));
    return _peer(await reader.message(), host);
  } finally {
    socket.destroy();
  }
}

Future<List<String>> localAddresses() async {
  final list = await NetworkInterface.list(type: InternetAddressType.IPv4);
  return [for (final i in list) ...i.addresses.map((a) => a.address)];
}
