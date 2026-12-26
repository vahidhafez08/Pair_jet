import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:transfer_core/transfer_core.dart';

/// Returns the addresses in a valid, unexpired PairJet code.
List<String>? parseQr(String raw) {
  try {
    if (raw.length > 1000) return null;
    final data = jsonDecode(raw);
    if (data
        case {'app': 'pairjet', 'v': 1, 'exp': int exp, 'ips': List ips}
        when exp > DateTime.now().millisecondsSinceEpoch) {
      return ips
          .whereType<String>()
          .where((ip) =>
              InternetAddress.tryParse(ip)?.type == InternetAddressType.IPv4)
          .take(5)
          .toList();
    }
  } on FormatException {
    return null;
  }
  return null;
}

class QrActions extends StatelessWidget {
  const QrActions({required this.self, required this.onConnected, super.key});
  final PeerInfo self;
  final void Function(String ip) onConnected;

  Future<void> _show(BuildContext context) async {
    final ips = await localAddresses();
    if (!context.mounted) return;
    final exp = DateTime.now()
        .add(const Duration(minutes: 5))
        .millisecondsSinceEpoch;
    final data = jsonEncode({'app': 'pairjet', 'v': 1, 'exp': exp, 'ips': ips});
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Scan with PairJet'),
        content: SizedBox(
          width: 260,
          height: 260,
          child: ips.isEmpty
              ? const Center(child: Text('No network connection'))
              : QrImageView(data: data, backgroundColor: Colors.white),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c), child: const Text('Close')),
        ],
      ),
    );
  }

  Future<void> _scan(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final raw = await Navigator.push<String>(
        context, MaterialPageRoute(builder: (_) => const ScanPage()));
    if (raw == null) return;
    void say(String text) =>
        messenger.showSnackBar(SnackBar(content: Text(text)));
    final ips = parseQr(raw);
    if (ips == null) return say('Invalid or expired QR code.');
    say('Connecting...');
    for (final ip in ips) {
      try {
        final peer =
            await sayHello(ip, self).timeout(const Duration(seconds: 4));
        if (!context.mounted) return;
        onConnected(ip);
        return say('Connected to ${peer.name}');
      } catch (_) {
        // Try the next address.
      }
    }
    say('Could not reach the device. Check Wi-Fi or hotspot.');
  }

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 12,
        runSpacing: 8,
        children: [
          FilledButton.icon(
            onPressed: () => _show(context),
            icon: const Icon(Icons.qr_code_rounded),
            label: const Text('Show QR'),
          ),
          if (Platform.isAndroid)
            FilledButton.tonalIcon(
              onPressed: () => _scan(context),
              icon: const Icon(Icons.qr_code_scanner_rounded),
              label: const Text('Scan QR'),
            ),
        ],
      );
}

class ScanPage extends StatefulWidget {
  const ScanPage({super.key});
  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  bool _done = false;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Scan QR')),
        body: MobileScanner(
          onDetect: (capture) {
            final value = capture.barcodes.firstOrNull?.rawValue;
            if (_done || value == null) return;
            _done = true;
            Navigator.pop(context, value);
          },
        ),
      );
}
