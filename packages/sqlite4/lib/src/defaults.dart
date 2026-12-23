import 'dart:typed_data';

import 'bindings.dart';
import 'numbers.dart';

/// What a column holds in the rows that are older than the column.
///
/// [text] is the default as `sqlite4_columns_numbers` describes it. SQLite turns it into the kind of value that the column
/// prefers, and so does this.
Object? defaultValue(int kind, String text, int affinity) {
  final value = switch (kind) {
    Default.number => _literal(text, affinity),
    Default.text => affinity >= Affinity.numeric ? numberIn(text) ?? text : text,
    Default.blob => Uint8List.fromList([
      for (var i = 0; i + 1 < text.length; i += 2) int.parse(text.substring(i, i + 2), radix: 16),
    ]),
    _ => null,
  };
  return value is int && affinity == Affinity.real ? value.toDouble() : value;
}

/// A number that stands in the statement.
Object _literal(String text, int affinity) {
  final isNegative = text.startsWith('-');
  final digits = isNegative ? text.substring(1) : text;
  final num number;
  if (digits.startsWith(RegExp('0[xX]'))) {
    // These are the bits of the number, so the largest one is -1.
    final bits = int.parse(digits);
    number = !isNegative
        ? bits
        : bits == smallest
        ? -bits.toDouble()
        : -bits;
  } else if (!isInteger.hasMatch(text)) {
    number = affinity == Affinity.blob || affinity == Affinity.text ? double.parse(text) : numberIn(text)!;
  } else if (int.tryParse(text) case final integer?) {
    number = integer;
  } else {
    // An integer that is too large stays a text, or it becomes a real.
    return affinity == Affinity.text ? text : numberIn(text)!;
  }
  if (affinity != Affinity.text) return number;
  return number is double ? textOf(number) : '$number';
}
