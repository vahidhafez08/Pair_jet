import 'dart:io';

import 'package:flutter/material.dart';
import 'package:transfer_core/transfer_core.dart';

import 'discovery.dart';
import 'files.dart';
import 'qr.dart';
import 'theme.dart';
import 'transfer.dart';

void main() => runApp(MaterialApp(
      title: 'PairJet',
      debugShowCheckedModeBanner: false,
      theme: pairJetTheme(Brightness.light),
      darkTheme: pairJetTheme(Brightness.dark),
      themeMode: ThemeMode.system,
      home: const Shell(),
    ));

const _tabs = [
  ('Home', Icons.home_rounded),
  ('Transfers', Icons.swap_horiz_rounded),
  ('Devices', Icons.computer_rounded),
  ('History', Icons.schedule_rounded),
  ('Settings', Icons.settings_rounded),
];

class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  final _server = HelloServer();
  final _transfers = Transfers();
  final _discovery = Discovery();
  final _ip = TextEditingController();
  final _pages = PageController();
  final _self = PeerInfo(
    Platform.isAndroid ? 'Android phone' : Platform.localHostname,
    Platform.operatingSystem,
  );

  int _tab = 0;
  bool _busy = false;
  String _status = '';
  String _addresses = '';

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      await _server.start(
        self: _self,
        onPeer: (p) {
          _ip.text = p.address;
          _notify('${p.name} connected (${p.address})');
        },
        onOffer: (offer) async =>
            mounted ? await _transfers.ask(context, offer) : false,
        onProgress: _transfers.received,
        onResult: _transfers.finishIncoming,
      );
      await _discovery.start(_self.name, defaultPort);
      final list = await localAddresses();
      if (mounted) setState(() => _addresses = list.join('  |  '));
    } catch (e) {
      _notify('Cannot receive connections: $e');
    }
  }

  void _selectDevice(String ip) {
    _ip.text = ip;
    setState(() => _tab = 0);
  }

  void _onQrConnected(String ip) {
    _ip.text = ip;
    setState(() => _tab = 0);
  }

  void _notify(String text) {
    if (!mounted) return;
    setState(() => _status = text);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _connect() async {
    setState(() => _busy = true);
    try {
      final peer = await sayHello(_ip.text.trim(), _self);
      _notify('Connected to ${peer.name}');
    } catch (_) {
      _notify('Could not connect. Check the IP and the Wi-Fi network.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _discovery.stop();
    _discovery.dispose();
    _server.stop();
    _ip.dispose();
    _pages.dispose();
    _transfers.dispose();
    super.dispose();
  }

  Widget _home() => ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: indigo.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Icon(
                  Icons.compare_arrows_rounded,
                  color: indigo,
                  size: 32,
                ),
              ),
              const SizedBox(width: 12),
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'PairJet',
                    style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
                  ),
                  Text('Connect. Share. Fly.', style: TextStyle(color: indigo)),
                ],
              ),
            ],
          ),
          const SizedBox(height: 20),
          Card(
            child: ListTile(
              leading: const Icon(Icons.devices_rounded, color: indigo),
              title: Text(_self.name),
              subtitle: Text(_addresses.isEmpty ? 'Finding network...' : _addresses),
            ),
          ),
          const SizedBox(height: 20),
          NearbyDevices(_discovery, onSelect: _selectDevice),
          const SizedBox(height: 12),
          Row(
            children: [
              _action('Send files', Icons.send_rounded, indigo,
                  () {
                    final host = _ip.text.trim();
                    setState(() => _tab = host.isEmpty ? 2 : 1);
                    if (host.isNotEmpty) _transfers.send(host, _self);
                  }),
              const SizedBox(width: 12),
              _action('Receive files', Icons.download_rounded, cyan,
                  () => _notify('Ready to receive. Keep the app open.')),
            ],
          ),
          const SizedBox(height: 24),
          FilledButton.tonalIcon(
            onPressed: () => setState(() => _tab = 2),
            icon: const Icon(Icons.add_link_rounded),
            label: const Text('Connect to a device'),
          ),
        ],
      );

  Widget _action(String label, IconData icon, Color color, VoidCallback tap) =>
      Expanded(
        child: Material(
          color: color,
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: tap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Column(
                children: [
                  Icon(icon, size: 34, color: color == cyan ? navy : Colors.white),
                  const SizedBox(height: 8),
                  Text(
                    label,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: color == cyan ? navy : Colors.white,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

  Widget _devices() => ListView(
        padding: const EdgeInsets.all(20),
        children: [
          QrActions(self: _self, onConnected: _onQrConnected),
          const SizedBox(height: 12),
          const Text(
            'No Wi-Fi? Turn on the hotspot on one device, connect the other to it, then scan the QR.',
          ),
          const SizedBox(height: 20),
          NearbyDevices(_discovery, onSelect: _selectDevice),
          const SizedBox(height: 20),
          Text('Your IP: $_addresses'),
          const SizedBox(height: 16),
          TextField(
            controller: _ip,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'Other device IP',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _busy ? null : _connect,
            child: Text(_busy ? 'Connecting...' : 'Connect'),
          ),
          const SizedBox(height: 16),
          Text(_status),
        ],
      );

  Widget _empty(IconData icon, String title, String text) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 56, color: indigo),
              const SizedBox(height: 12),
              Text(
                title,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(text, textAlign: TextAlign.center),
            ],
          ),
        ),
      );

  Widget _page(int i) => switch (i) {
        0 => _home(),
        1 => TransfersView(_transfers,
            onSendFolder: () =>
                _transfers.sendFolder(_ip.text.trim(), _self)),
        2 => _devices(),
        3 => _empty(Icons.schedule_rounded, 'No history yet',
            'Your transfers will appear here.'),
        _ => const SettingsView(),
      };

  @override
  Widget build(BuildContext context) {
    final mobile = Platform.isAndroid;
    if (mobile) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_pages.hasClients && _pages.page?.round() != _tab) {
          _pages.jumpToPage(_tab);
        }
      });
    }
    final bar = NavigationBar(
      selectedIndex: _tab,
      onDestinationSelected: (i) => setState(() => _tab = i),
      destinations: [
        for (final (label, icon) in _tabs)
          NavigationDestination(icon: Icon(icon), label: label),
      ],
    );
    return Scaffold(
      body: SafeArea(
        child: mobile
            ? PageView.builder(
                controller: _pages,
                reverse: true, // right-to-left page order
                itemCount: _tabs.length,
                onPageChanged: (i) => setState(() => _tab = i),
                itemBuilder: (_, i) => _page(i),
              )
            : _page(_tab),
      ),
      bottomNavigationBar: mobile
          ? Directionality(textDirection: TextDirection.rtl, child: bar)
          : Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Flexible(
                child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 600),
                    child: bar),
              ),
            ]),
    );
  }
}
