import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:transfer_core/transfer_core.dart';

import 'files.dart';

String _mb(num bytes) => '${(bytes / 1048576).toStringAsFixed(1)} MB';

class Item {
  Item(this.name);
  final String name;
  double progress = 0, speed = 0;
  String status = 'Waiting';
  String? open;
  void Function()? cancel;
  final clock = Stopwatch()..start();
  int last = 0;
}

class _Batch {
  _Batch(this.files, this.bytes);
  int files, bytes;
}

class Transfers extends ChangeNotifier {
  final items = <Item>[];
  final incoming = <Offer, Item>{};
  final _approved = <String, _Batch>{};
  bool _asking = false, _picking = false, _disposed = false;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Item _add(String name) {
    final item = Item(name);
    items.insert(0, item);
    _changed();
    return item;
  }

  void _progress(Item item, String status, int done, int size) {
    final ms = item.clock.elapsedMilliseconds;
    if (ms < 500 && done < size) return;
    item.speed = ms == 0 ? 0 : (done - item.last) * 1000 / ms;
    item.last = done;
    item.clock.reset();
    item.status = status;
    item.progress = size == 0 ? 1 : done / size;
    _changed();
  }

  void _end(Item item, String status) {
    item.status = status;
    item.speed = 0;
    item.cancel = null;
    _changed();
  }

  void received(Offer offer, int done) {
    final item = incoming[offer];
    if (item != null) _progress(item, 'Receiving', done, offer.size);
  }

  Future<bool> ask(BuildContext context, Offer offer) async {
    final key = '${offer.peer.address}/${offer.batch}';
    var batch = _approved[key];
    if (batch == null || offer.size > batch.bytes) {
      if (_asking || !context.mounted) return false;
      _asking = true;
      final navigator = Navigator.of(context);
      final route = DialogRoute<bool>(
        context: context,
        barrierDismissible: false,
        builder: (c) => AlertDialog(
          title: const Text('Incoming transfer'),
          content: Text('${offer.peer.name} (${offer.peer.address})\n'
              '${offer.count} file(s), ${_mb(offer.total)}\n'
              'First: ${offer.path}'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Decline')),
            FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Accept')),
          ],
        ),
      );
      final timer = Timer(const Duration(seconds: 50), () {
        if (route.isActive) navigator.removeRoute(route);
      });
      final ok = await navigator.push<bool>(route) ?? false;
      timer.cancel();
      _asking = false;
      if (!ok) return false;
      batch = _Batch(offer.count, offer.total);
      if (offer.batch.isNotEmpty) _approved[key] = batch;
    }
    batch.files--;
    batch.bytes -= offer.size;
    if (batch.files <= 0) _approved.remove(key);
    incoming[offer] = _add(offer.path)..cancel = offer.cancel;
    return true;
  }

  Future<void> finishIncoming(Offer offer, String? tempPath) async {
    final item = incoming.remove(offer);
    if (item == null) return;
    if (tempPath == null) {
      _approved.remove('${offer.peer.address}/${offer.batch}');
      return _end(item, 'Failed or cancelled');
    }
    item.cancel = null;
    try {
      if (Platform.isAndroid) {
        item.open = await filesChannel.invokeMethod<String>(
            'save', {'source': tempPath, 'path': offer.path});
        await File(tempPath).parent.delete(recursive: true);
        item.progress = 1;
        _end(item, 'Saved to Download/PairJet/${offer.path}');
        return;
      }
      final root = await saveRoot();
      final parts = offer.path.split('/');
      final name = parts.removeLast();
      final folder = [root, ...parts].join(Platform.pathSeparator);
      await Directory(folder).create(recursive: true);
      var target = '$folder${Platform.pathSeparator}$name';
      if (await File(target).exists()) {
        target = '$folder${Platform.pathSeparator}'
            '${DateTime.now().millisecondsSinceEpoch}_$name';
      }
      await File(tempPath).copy(target);
      await File(tempPath).parent.delete(recursive: true);
      item.progress = 1;
      item.open = target;
      _end(item, 'Saved to $target');
    } catch (_) {
      _end(item, 'Could not save. Temporary file: $tempPath');
      rethrow;
    }
  }

  Future<void> send(String host, PeerInfo self) async {
    if (_picking) return;
    _picking = true;
    final files = await FilePicker.pickFiles().whenComplete(() {
      _picking = false;
    });
    await _sendAll(host, self, {
      for (final f in files)
        if (f.path != null) f.path!: f.name,
    });
  }

  Future<void> sendFolder(String host, PeerInfo self) async {
    if (host.isEmpty) {
      return _end(_add('Folder'), 'Choose a device first');
    }
    final root = await FilePicker.getDirectoryPath();
    if (root == null) return;
    try {
      final base = root.split(Platform.pathSeparator).last;
      final files = <String, String>{};
      await for (final e
          in Directory(root).list(recursive: true, followLinks: false)) {
        if (e is File) {
          files[e.path] = '$base/${e.path.substring(root.length + 1)}';
        }
      }
      await _sendAll(host, self, files);
    } on FileSystemException {
      _end(_add('Folder'), 'Could not read folder');
    }
  }

  Future<void> _sendAll(
      String host, PeerInfo self, Map<String, String> files) async {
    if (files.isEmpty) return;
    final cancel = Cancel();
    final batch = '${Random.secure().nextInt(1 << 32)}';
    Item? item;
    try {
      var total = 0;
      for (final path in files.keys) {
        total += await File(path).length();
      }
      for (final file in files.entries) {
        if (cancel.cancelled) return;
        final current = item = _add(file.value)..cancel = cancel.cancel;
        final ok = await sendFile(host, self, file.key, file.value,
            batch: batch,
            count: files.length,
            total: total,
            cancel: cancel,
            onProgress: (sent, size) =>
                _progress(current, 'Sending', sent, size));
        if (!ok) return _end(current, 'Declined, busy or cancelled');
        current.progress = 1;
        if (Platform.isWindows) current.open = file.key;
        _end(current, 'Sent');
      }
    } catch (_) {
      _end(item ?? _add('Transfer'),
          cancel.cancelled ? 'Cancelled' : 'Failed');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class TransfersView extends StatelessWidget {
  const TransfersView(this.transfers, {this.onSendFolder, super.key});
  final Transfers transfers;
  final VoidCallback? onSendFolder;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: transfers,
        builder: (_, __) => ListView(children: [
          if (Platform.isWindows)
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton(
                  onPressed: onSendFolder, child: const Text('Send folder')),
            ),
          if (transfers.items.isEmpty)
            const ListTile(title: Text('No transfers yet')),
          for (final item in transfers.items)
            ListTile(
              onTap: item.open == null
                  ? null
                  : () => openPath(item.open!).catchError((_) {
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Cannot open file')));
                      }),
              title: Text(item.name),
              subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${item.status} · ${(item.progress * 100).round()}%'
                        '${item.speed > 0 ? ' · ${_mb(item.speed)}/s' : ''}'),
                    LinearProgressIndicator(value: item.progress),
                  ]),
              trailing: item.cancel == null
                  ? null
                  : IconButton(
                      tooltip: 'Cancel',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: item.cancel),
            ),
        ]),
      );
}
