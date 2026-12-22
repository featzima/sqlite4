import 'dart:typed_data';

import 'bindings.dart';

/// What a column holds in the rows that are older than the column.
///
/// [text] is the default as `sqlite4_columns_numbers` describes it. SQLite turns it into the kind of value that the column
/// prefers, and so does this.
Object? defaultValue(int kind, String text, int affinity) {
  final value = switch (kind) {
    Default.number => _literal(text, affinity),
    Default.text => affinity >= Affinity.numeric ? _numberIn(text) ?? text : text,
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
        : bits == _smallest
        ? -bits.toDouble()
        : -bits;
  } else if (!_isInteger.hasMatch(text)) {
    number = affinity == Affinity.blob || affinity == Affinity.text ? double.parse(text) : _numberIn(text)!;
  } else if (int.tryParse(text) case final integer?) {
    number = integer;
  } else {
    // An integer that is too large stays a text, or it becomes a real.
    return affinity == Affinity.text ? text : _numberIn(text)!;
  }
  if (affinity != Affinity.text) return number;
  return number is double ? textOf(number) : '$number';
}

/// The number that a text consists of, or null if it is something else.
num? _numberIn(String text) {
  final number = _isNumber.firstMatch(text)?[1];
  if (number == null) return null;
  if (_isInteger.hasMatch(number)) {
    if (int.tryParse(number) case final integer?) return integer;
  }
  final real = double.parse(number);
  final isWhole = real > _smallest && real < -_smallest.toDouble() && real == real.truncateToDouble();
  return isWhole ? real.toInt() : real;
}

/// A real as SQLite writes it: with 17 digits, or with fewer if those name the same number. In rare cases SQLite's last digit
/// of 17 is off by one, and this one isn't.
String textOf(double value) {
  if (value == 0) return '0.0';
  if (value.isInfinite) return value < 0 ? '-Inf' : 'Inf';
  final size = value.abs();
  final (long, _) = _digits(size.toStringAsExponential(17));
  final (short, _) = _digits(size.toStringAsExponential());
  final isShort = short.length < 15 && (long.startsWith('99', 14) || long.startsWith('000', 13));
  var (digits, exponent) = _digits(isShort ? size.toStringAsExponential() : size.toStringAsExponential(16));
  digits = digits.replaceFirst(RegExp(r'0+$'), '');
  final sign = value < 0 ? '-' : '';
  String fraction(String digits) => digits.isEmpty ? '0' : digits;
  if (exponent < -4 || exponent > 16) {
    final power = '${exponent.abs()}'.padLeft(2, '0');
    return '$sign${digits[0]}.${fraction(digits.substring(1))}e${exponent < 0 ? '-' : '+'}$power';
  }
  if (exponent < 0) return '${sign}0.${'0' * (-exponent - 1)}$digits';
  digits = digits.padRight(exponent + 1, '0');
  return '$sign${digits.substring(0, exponent + 1)}.${fraction(digits.substring(exponent + 1))}';
}

/// The digits of a number in a form such as `1.5e+3`, and its power of ten.
(String, int) _digits(String text) => switch (text.split('e')) {
  [final digits, final exponent] => (digits.replaceFirst('.', ''), int.parse(exponent)),
  _ => throw StateError(text),
};

const int _smallest = -0x8000000000000000;
final RegExp _isInteger = RegExp(r'^[+-]?\d+$');
final RegExp _isNumber = RegExp(r'^[ \t\n\v\f\r]*([+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?)[ \t\n\v\f\r]*$');
