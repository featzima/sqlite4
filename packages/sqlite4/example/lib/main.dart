import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite4/sqlite4.dart';

void main() => runApp(const ExampleApp());

/// Shows the mountains that `assets/mountains.db` has, and who was the first on top.
class const ExampleApp({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'sqlite4',
    home: Scaffold(
      appBar: AppBar(title: const Text('Above 8,000 metres')),
      body: const MountainList(),
    ),
  );
}

class const MountainList({super.key}) extends StatefulWidget {
  @override
  State<MountainList> createState() => _MountainListState();
}

class _MountainListState extends State<MountainList> {
  late final Future<List<SqlRow>> _mountains = _read();
  Database? _database;

  /// Reads the table in another isolate, so that even a large one can't hold up the app.
  Future<List<SqlRow>> _read() async {
    final path = await copyOfAsset('mountains.db');
    final mountains = await Isolate.run(() {
      final database = Database.open(path);
      try {
        return database.table('mountain').rows.toList();
      } finally {
        database.close();
      }
    });
    if (mounted) _database = Database.open(path);
    return mountains;
  }

  /// An index finds these few rows, so there is no need for another isolate.
  String _climbers(int mountain) =>
      _database!.table('climber').where({'mountain': mountain}).map((row) => row['name']).join(', ');

  @override
  void dispose() {
    _database?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _mountains,
    builder: (context, snapshot) => switch (snapshot) {
      AsyncSnapshot(:final error?) => Center(child: Text('$error')),
      AsyncSnapshot(:final data?) => ListView(
        children: [
          for (final {'id': id as int, 'name': name as String, 'height': height as int, 'climbed': climbed as int?}
              in data)
            ExpansionTile(
              title: Text(name),
              subtitle: Text('$height m'),
              children: [
                // It is built when somebody opens it.
                if (climbed != null)
                  Builder(
                    builder: (context) =>
                        ListTile(title: Text(_climbers(id)), subtitle: Text('First climbed in $climbed')),
                  ),
              ],
            ),
        ],
      ),
      _ => const Center(child: CircularProgressIndicator()),
    },
  );
}

/// Copies a file from the app's assets, which have no path, to a place where they have one. An app that keeps its database
/// would take the folder that `path_provider` names.
Future<String> copyOfAsset(String name) async {
  final data = await rootBundle.load('assets/$name');
  final file = File('${Directory.systemTemp.path}/$name');
  await file.writeAsBytes(Uint8List.sublistView(data), flush: true);
  return file.path;
}
