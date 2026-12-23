/// How SQLite turns texts into numbers, and numbers into texts.
library;

/// The number that a text consists of, or null if it is something else.
num? numberIn(String text) {
  final number = _isNumber.firstMatch(text)?[1];
  if (number == null) return null;
  if (isInteger.hasMatch(number)) {
    if (int.tryParse(number) case final integer?) return integer;
  }
  final real = double.parse(number);
  return integerIn(real) ?? real;
}

/// The integer that a real equals, or null if there is none. As in SQLite, the smallest one of 64 bits doesn't count.
int? integerIn(double real) =>
    real > smallest && real < -smallest.toDouble() && real == real.truncateToDouble() ? real.toInt() : null;

/// Whether two numbers are exactly the same. Dart's own comparison rounds an integer to a double if the other one is that.
bool isSameNumber(num one, num other) => switch ((one, other)) {
  (final int integer, final double real) || (final double real, final int integer) =>
    integer.toDouble() == real && real < -smallest.toDouble() && real.toInt() == integer,
  _ => one == other,
};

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

/// The smallest integer of 64 bits.
const int smallest = -0x8000000000000000;

final RegExp isInteger = RegExp(r'^[+-]?\d+$');
final RegExp _isNumber = RegExp(r'^[ \t\n\v\f\r]*([+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?)[ \t\n\v\f\r]*$');
