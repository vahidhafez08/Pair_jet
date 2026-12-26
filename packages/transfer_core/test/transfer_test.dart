import 'dart:async';
import 'dart:io';

import 'package:test/test.dart';
import 'package:transfer_core/transfer_core.dart';

void main() {
  test('two peers exchange hello', () async {
    final server = HelloServer();
    String? seen;
    await server.start(
      self: const PeerInfo('PC', 'windows'),
      onPeer: (p) => seen = p.name,
      port: 0,
    );
    try {
      final reply = await sayHello(
        '127.0.0.1',
        const PeerInfo('Phone', 'android'),
        port: server.port,
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(reply.name, 'PC');
      expect(seen, 'Phone');
    } finally {
      await server.stop();
    }
  });

  test('transfers a file and verifies the received contents', () async {
    final root = await Directory.systemTemp.createTemp('pairjet_test_');
    final source = File('${root.path}/source.bin');
    final bytes = List<int>.generate(128 * 1024, (i) => i % 251);
    await source.writeAsBytes(bytes);

    final server = HelloServer();
    final result = Completer<String?>();
    await server.start(
      self: const PeerInfo('Receiver', 'windows'),
      onPeer: (_) {},
      onOffer: (offer) async {
        expect(offer.file, 'payload.bin');
        expect(offer.size, bytes.length);
        return true;
      },
      onResult: (offer, path) async {
        if (!result.isCompleted) result.complete(path);
      },
      port: 0,
    );

    try {
      final sent = await sendFile(
        '127.0.0.1',
        const PeerInfo('Sender', 'android'),
        source.path,
        'payload.bin',
        port: server.port,
      );
      expect(sent, isTrue);
      final savedPath = await result.future.timeout(
        const Duration(seconds: 5),
      );
      expect(savedPath, isNotNull);
      expect(await File(savedPath!).readAsBytes(), bytes);
    } finally {
      await server.stop();
      await root.delete(recursive: true);
    }
  });

  test('returns false when the receiver declines', () async {
    final root = await Directory.systemTemp.createTemp('pairjet_decline_');
    final source = File('${root.path}/source.txt');
    await source.writeAsString('hello');

    final server = HelloServer();
    await server.start(
      self: const PeerInfo('Receiver', 'windows'),
      onPeer: (_) {},
      onOffer: (_) async => false,
      port: 0,
    );

    try {
      final sent = await sendFile(
        '127.0.0.1',
        const PeerInfo('Sender', 'android'),
        source.path,
        'source.txt',
        port: server.port,
      );
      expect(sent, isFalse);
    } finally {
      await server.stop();
      await root.delete(recursive: true);
    }
  });

  test('sanitizes incoming filenames', () {
    expect(safeName(r'../folder/hello.txt'), 'hello.txt');
    expect(safeName('CON'), 'file_CON');
    expect(safeName(''), 'file_');
  });
  
  test('safePath removes traversal segments and absolute roots', () {
    expect(safePath('../folder/../../secret.txt'), 'folder/secret.txt');
    expect(safePath('/absolute/path/file.txt'), 'absolute/path/file.txt');
    expect(
      safePath(r'C:\absolute\path\file.txt'),
      'C_/absolute/path/file.txt',
    );
  });
}
