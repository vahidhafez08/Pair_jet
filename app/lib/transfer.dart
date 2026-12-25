import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:transfer_core/transfer_core.dart';

class Item {
  Item(this.name);
  final String name;
  double progress = 0;
  String status = 'Waiting';
}

class Transfers extends ChangeNotifier {
  final items = <Item>[];
  final incoming = <Offer, Item>{};
  bool _sending = false;
  bool _disposed = false;

  Item add(String name) {
    final item = Item(name);
    items.insert(0, item);
    if (!_disposed) notifyListeners();
    return item;
  }

  void update(Item item, String status, [double? progress]) {
    if (_disposed) return;
    final nextProgress = progress ?? item.progress;
    final changed = item.status != status ||
        nextProgress - item.progress >= 0.01 ||
        nextProgress == 1;
    if (!changed) return;
    item.status = status;
    item.progress = nextProgress.clamp(0.0, 1.0).toDouble();
    notifyListeners();
  }

  void received(Offer offer, int done) {
    final item = incoming[offer];
    if (item == null) return;
    update(item, 'Receiving',
        offer.size == 0 ? 1 : done / offer.size);
  }

  Future<bool> ask(BuildContext context, Offer offer) async {
    if (!context.mounted || _disposed) return false;
    final navigator = Navigator.of(context);
    final route = DialogRoute<bool>(
      context: context,
      barrierDismissible: false,
      builder: (c) => AlertDialog(
        title: const Text('Incoming file'),
        content: Text(
          '${offer.peer.name} (${offer.peer.address})\n'
          '${offer.file}\n'
          '${(offer.size / 1048576).toStringAsFixed(1)} MB',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Decline'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Accept'),
          ),
        ],
      ),
    );
    final timer = Timer(const Duration(seconds: 50), () {
      if (route.isActive) navigator.removeRoute(route);
    });
    final accepted = await navigator.push<bool>(route) ?? false;
    timer.cancel();
    if (!accepted || !context.mounted || _disposed) return false;
    incoming[offer] = add(offer.file);
    return true;
  }

  Future<void> finishIncoming(Offer offer, String? tempPath) async {
    final item = incoming.remove(offer);
    if (item == null) return;
    if (tempPath == null) {
      update(item, 'Failed');
      return;
    }

    update(item, 'Saving...', 1);
    try {
      if (!FilePicker.supportsSaveFileFromStream) {
        update(item, 'Received in temporary storage: $tempPath', 1);
        return;
      }
      final file = File(tempPath);
      final uri = await FilePicker.saveFileFromStream(
        fileName: offer.file,
        dialogTitle: 'Save received file',
        data: file.openRead().map(Uint8List.fromList),
      );
      if (uri == null) {
        update(item, 'Received in temporary storage: $tempPath', 1);
        return;
      }
      if (await file.exists()) await file.delete();
      final tempDir = file.parent;
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
      update(item, 'Saved to $uri', 1);
    } catch (_) {
      update(item, 'Received in temporary storage: $tempPath', 1);
    }
  }

  Future<void> send(String host, PeerInfo self) async {
    if (_sending || _disposed) return;
    _sending = true;
    try {
      final file = await FilePicker.pickFile();
      final path = file?.path;
      if (file == null) return;
      if (path == null || path.isEmpty) {
        final item = add(file.name);
        update(item, 'Could not access selected file');
        return;
      }

      final item = add(file.name);
      try {
        final ok = await sendFile(
          host,
          self,
          path,
          file.name,
          onProgress: (sent, size) =>
              update(item, 'Sending', size == 0 ? 1 : sent / size),
        );
        update(item, ok ? 'Sent' : 'Declined or receiver busy', ok ? 1 : null);
      } catch (_) {
        update(item, 'Failed');
      }
    } finally {
      _sending = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class TransfersView extends StatelessWidget {
  const TransfersView(this.transfers, {super.key});
  final Transfers transfers;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: transfers,
        builder: (_, __) => transfers.items.isEmpty
            ? const Center(child: Text('No transfers yet'))
            : ListView(
                children: [
                  for (final item in transfers.items)
                    ListTile(
                      title: Text(item.name),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${item.status} '
                            '${(item.progress * 100).round()}%',
                          ),
                          LinearProgressIndicator(value: item.progress),
                        ],
                      ),
                    ),
                ],
              ),
      );
}
