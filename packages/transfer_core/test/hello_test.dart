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
    final reply = await sayHello(
      '127.0.0.1',
      const PeerInfo('Phone', 'android'),
      port: server.port,
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(reply.name, 'PC');
    expect(seen, 'Phone');
    await server.stop();
  });
}
