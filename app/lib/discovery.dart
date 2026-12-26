import 'dart:math';

import 'package:bonsoir/bonsoir.dart';
import 'package:flutter/material.dart';

const _type = '_pairjet._tcp';

class Discovery extends ChangeNotifier {
  final devices = <String, String>{}; // service name -> IPv4
  final _id = '${Random.secure().nextInt(1 << 32)}';
  BonsoirBroadcast? _broadcast;
  BonsoirDiscovery? _search;
  bool _stopped = false;
  String? error;

  Future<void> start(String name, int port) async {
    try {
      final broadcast = BonsoirBroadcast(
        service: BonsoirService(
            name: name, type: _type, port: port, attributes: {'id': _id}),
      );
      _broadcast = broadcast;
      await broadcast.initialize();
      await broadcast.start();

      final search = BonsoirDiscovery(type: _type);
      _search = search;
      await search.initialize();
      search.eventStream!.listen((event) {
        if (_stopped) return;
        switch (event) {
          case BonsoirDiscoveryServiceFoundEvent():
            final BonsoirService? s = event.service;
            s?.resolve(search.serviceResolver);
          case BonsoirDiscoveryServiceResolvedEvent():
            _add(event.service);
          case BonsoirDiscoveryServiceUpdatedEvent():
            _add(event.service);
          case BonsoirDiscoveryServiceLostEvent():
            final BonsoirService? s = event.service;
            devices.remove(s?.name);
            notifyListeners();
          default:
            break;
        }
      });
      await search.start();
    } catch (_) {
      error = 'Automatic discovery is unavailable. Enter the IP manually.';
      notifyListeners();
    }
  }

  void _add(BonsoirService? service) {
    if (service == null || service.attributes['id'] == _id) return;
    for (final address in service.hostAddresses) {
      // IPv4 only, because the server listens on IPv4.
      if (address.contains('.') && !address.contains(':')) {
        devices[service.name] = address;
        notifyListeners();
        return;
      }
    }
  }

  Future<void> stop() async {
    _stopped = true;
    await _search?.stop();
    await _broadcast?.stop();
  }
}

class NearbyDevices extends StatelessWidget {
  const NearbyDevices(this.discovery, {required this.onSelect, super.key});
  final Discovery discovery;
  final void Function(String ip) onSelect;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: discovery,
        builder: (_, __) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Nearby devices',
                style: Theme.of(context).textTheme.titleMedium),
            if (discovery.devices.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(discovery.error ??
                    'Searching... Keep PairJet open on both devices.'),
              ),
            for (final entry in discovery.devices.entries)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.devices_rounded),
                  title: Text(entry.key),
                  subtitle: Text(entry.value),
                  onTap: () => onSelect(entry.value),
                ),
              ),
          ],
        ),
      );
}
