import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const filesChannel = MethodChannel('pairjet/files');

File get _config =>
    File('${Platform.environment['APPDATA']}\\PairJet\\folder.txt');

Future<String> saveRoot() async {
  try {
    final path = (await _config.readAsString()).trim();
    if (path.isNotEmpty) return path;
  } on FileSystemException {
    // Not chosen yet.
  }
  return '${Platform.environment['USERPROFILE']}\\Downloads\\PairJet';
}

Future<void> openPath(String path) async {
  if (Platform.isAndroid) {
    await filesChannel.invokeMethod<void>('open', {'uri': path});
    return;
  }
  // Never run received programs; show them in Explorer instead.
  final risky = RegExp(
      r'\.(exe|msi|bat|cmd|com|scr|ps1|vbs|js|jar|lnk|reg|hta|wsf)$',
      caseSensitive: false);
  await Process.start(
      'explorer.exe', risky.hasMatch(path) ? ['/select,', path] : [path]);
}

class SettingsView extends StatefulWidget {
  const SettingsView({super.key});
  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  Future<void> _choose() async {
    final folder = await FilePicker.getDirectoryPath();
    if (folder == null) return;
    await _config.parent.create(recursive: true);
    await _config.writeAsString(folder);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => ListView(children: [
        FutureBuilder<String>(
          future: Platform.isWindows
              ? saveRoot()
              : Future.value('Download/PairJet'),
          builder: (_, snapshot) => ListTile(
            leading: const Icon(Icons.folder_rounded),
            title: const Text('Save received files to'),
            subtitle: Text(snapshot.data ?? ''),
            trailing: Platform.isWindows
                ? TextButton(onPressed: _choose, child: const Text('Change'))
                : null,
          ),
        ),
      ]);
}
