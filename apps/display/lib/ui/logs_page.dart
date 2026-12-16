import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'package:nmos_core/nmos_core.dart';
import 'package:nmos_ui/nmos_ui.dart';

import '../display_controller.dart';
import '../strings.dart';

class LogsPage extends StatefulWidget {
  const LogsPage({super.key, required this.controller, required this.strings});

  final DisplayController controller;
  final DisplayStrings strings;

  @override
  State<LogsPage> createState() => _LogsPageState();
}

class _LogsPageState extends State<LogsPage> {
  LogLevel? _filter;
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final logs = widget.controller.logs;
    final entries = logs.entries.where((e) {
      if (_filter != null && e.level != _filter) return false;
      if (_search.isNotEmpty) {
        final q = _search.toLowerCase();
        if (!e.message.toLowerCase().contains(q) && !e.category.toLowerCase().contains(q)) {
          return false;
        }
      }
      return true;
    }).toList();
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('Logs', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
              const Spacer(),
              IconButton(
                tooltip: 'Clear',
                icon: const Icon(Icons.delete_sweep_outlined, size: 20),
                onPressed: () {
                  logs.clear();
                  setState(() {});
                },
              ),
              IconButton(
                tooltip: 'Export',
                icon: const Icon(Icons.file_download_outlined, size: 20),
                onPressed: () async {
                  final messenger = ScaffoldMessenger.of(context);
                  final dir = await getApplicationDocumentsDirectory();
                  final file = File('${dir.path}${Platform.pathSeparator}nmos-av-lab-logs.txt');
                  await file.writeAsString(logs.exportText());
                  if (!context.mounted) return;
                  messenger.showSnackBar(SnackBar(content: Text('Logs exported to ${file.path}')));
                },
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  decoration: const InputDecoration(hintText: 'Filter text'),
                  onChanged: (v) => setState(() => _search = v.trim()),
                ),
              ),
              const SizedBox(width: 8),
              DropdownButton<LogLevel?>(
                value: _filter,
                onChanged: (v) => setState(() => _filter = v),
                items: const [
                  DropdownMenuItem(value: null, child: Text('All')),
                  DropdownMenuItem(value: LogLevel.debug, child: Text('Debug')),
                  DropdownMenuItem(value: LogLevel.info, child: Text('Info')),
                  DropdownMenuItem(value: LogLevel.warning, child: Text('Warn')),
                  DropdownMenuItem(value: LogLevel.error, child: Text('Error')),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: LogListView(entries: entries, stream: logs.stream, compact: true),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
