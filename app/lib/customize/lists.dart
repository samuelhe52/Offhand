import 'dart:math';

import '../core.dart';

/// Early versions saved some rows without an ID, or twice with the same one.
/// The ID a row gets here stays the same until the list is saved with it.
List<Json> identified(List<Json> rows, String prefix) {
  final used = <String>{};
  return [
    for (final (index, row) in rows.indexed)
      {...row, 'id': _unused(row['id'], '${prefix}_$index', used)},
  ];
}

String _unused(Object? saved, String fallback, Set<String> used) {
  var id = saved is String && saved.isNotEmpty ? saved : fallback;
  while (!used.add(id)) {
    id += '_';
  }
  return id;
}

/// The rows in the order of [ids]. Rows it does not know come last.
List<Json> inOrder(List<Json> rows, List<String> ids) {
  final rest = {for (final row in rows) row['id']: row};
  return [for (final id in ids) ?rest.remove(id), ...rest.values];
}

String newId() {
  final random = Random.secure();
  return [
    for (var part = 0; part < 4; part++)
      random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0'),
  ].join();
}
