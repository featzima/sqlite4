import 'dart:math';
import 'dart:typed_data';

import 'package:sqlite4/src/defaults.dart';
import 'package:test/test.dart';

import 'sqlite.dart';

final Uint32List _bits = Uint32List(2);
final Float64List _real = .sublistView(_bits);

/// The only expression that names each real exactly.
String _exact(double real) {
  if (real == 0) return '0.0';
  _real[0] = real;
  final exponent = (_bits[1] >> 20) & 0x7ff;
  final mantissa = ((_bits[1] & 0xfffff) << 32 | _bits[0]) + (exponent == 0 ? 0 : 1 << 52);
  return 'ieee754(${real < 0 ? '-' : ''}$mantissa, ${max(exponent, 1) - 1075})';
}

/// Checks the texts of these numbers against SQLite's, and gives how many differ.
///
/// SQLite only computes 17 digits, and the last one isn't always right. So its text can be another one in rare cases, but both
/// have to name the same number.
int _differences(List<double> numbers) {
  final questions = [for (final number in numbers) 'SELECT CAST(${_exact(number)} AS TEXT);\n'];
  final answers = run('${temporary().path}/none.db', questions.join()).trim().split('\n');
  expect(answers, hasLength(numbers.length));
  var differences = 0;
  for (final (i, number) in numbers.indexed) {
    final ours = textOf(number), theirs = answers[i];
    if (ours == theirs) continue;
    differences++;
    if (double.parse(ours) != number || double.parse(theirs) != number) fail('$number: $ours, but SQLite says $theirs');
  }
  return differences;
}

void main() {
  final random = Random(1);

  test('reals with few digits as text', () {
    final numbers = [
      ...[0.0, 1.0, 0.1, 100.0, 1e16, 1e17, 1e22, 1e-4, 1e-5, 9e15, 1e100, 1.5e-100],
      for (var i = 0; i < 20000; i++) ...[
        (random.nextInt(1 << 32) - (1 << 31)) / pow(10, random.nextInt(12)),
        double.parse('${random.nextInt(1000)}e${random.nextInt(40) - 20}'),
      ],
    ];
    expect(_differences(numbers), lessThan(numbers.length ~/ 1000));
  });

  test('any reals as text', () {
    final numbers = [
      ...[5e-324, 1.7976931348623157e308, 2.2250738585072014e-308, 123456789012345680.0],
      for (var i = 0; i < 20000; i++) ...[
        random.nextDouble(),
        if ((_bits..setAll(0, [random.nextInt(1 << 32), random.nextInt(1 << 32)])).isNotEmpty && _real[0].isFinite)
          _real[0],
      ],
    ];
    expect(_differences(numbers), lessThan(numbers.length ~/ 15));
  });
}
