import 'dart:io';

import 'package:flutter/material.dart';
import 'package:transfer_core/transfer_core.dart';

void main() => runApp(MaterialApp(
      title: 'PairJet',
      theme: ThemeData(colorSchemeSeed: Colors.indigo),
      darkTheme: ThemeData(
          colorSchemeSeed: Colors.indigo, brightness: Brightness.dark),
      home: const HomePage(),
    ));

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _server = HelloServer();
  final _ip = TextEditingController();
  final _self = PeerInfo(
    Platform.isAndroid ? 'Android phone' : Platform.localHostname,
    Platform.operatingSystem,
  );
  String _status = 'Starting...';
  String _addresses = '';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  void _show(String text) {
    if (mounted) setState(() => _status = text);
  }

  Future<void> _start() async {
    try {
      await _server.start(
        self: _self,
        onPeer: (p) => _show('Hello from ${p.name} (${p.address})'),
      );
      final list = await localAddresses();
      if (!mounted) return;
      setState(() => _addresses = list.join('\n'));
      _show('Ready');
    } catch (e) {
      _show('Cannot start: $e');
    }
  }

  Future<void> _connect() async {
    setState(() => _busy = true);
    try {
      final peer = await sayHello(_ip.text.trim(), _self);
      _show('Connected to ${peer.name} (${peer.platform})');
    } catch (e) {
      _show('Connection failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _server.stop();
    _ip.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('PairJet')),
        body: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const Text('This device IP:'),
            SelectableText(_addresses,
                style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 24),
            TextField(
              controller: _ip,
              decoration: const InputDecoration(
                  labelText: 'Other device IP',
                  border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _busy ? null : _connect,
              child: const Text('Connect'),
            ),
            const SizedBox(height: 24),
            Text(_status),
          ],
        ),
      );
}
