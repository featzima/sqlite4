import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite4/sqlite4.dart';

void main() => runApp(const ExampleApp());

/// Shows the mountains that `assets/mountains.db` has.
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

  /// Reads the table in another isolate, so that even a large one can't hold up the app.
  static Future<List<SqlRow>> _read() async {
    final path = await copyOfAsset('mountains.db');
    return Isolate.run(() {
      final database = Database.open(path);
      try {
        return database.table('mountain').rows.toList();
      } finally {
        database.close();
      }
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _mountains,
    builder: (context, snapshot) => switch (snapshot) {
      AsyncSnapshot(:final error?) => Center(child: Text('$error')),
      AsyncSnapshot(:final data?) => ListView(
        children: [
          for (final {'name': name as String, 'height': height as int, 'climbed': climbed as int?} in data)
            ListTile(
              title: Text(name),
              subtitle: climbed == null ? null : Text('First climbed in $climbed'),
              trailing: Text('$height m'),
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
