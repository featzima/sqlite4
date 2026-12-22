import 'dart:convert';
import 'dart:typed_data';

/// How a database keeps its texts.
enum TextEncoding {
  utf8,
  utf16le,
  utf16be;

  /// The number is from the file's header. An empty file has a 0 there.
  static TextEncoding of(int number) => switch (number & 3) {
    2 => .utf16le,
    3 => .utf16be,
    _ => .utf8,
  };

  /// What is no text in this encoding becomes the letter U+FFFD.
  String decode(Uint8List bytes) {
    if (this == .utf8) return const Utf8Decoder(allowMalformed: true).convert(bytes);
    final data = ByteData.sublistView(bytes);
    final Endian order = this == .utf16le ? .little : .big;
    return .fromCharCodes([for (var i = 0; i + 1 < bytes.length; i += 2) data.getUint16(i, order)]);
  }
}

/// The values that a call gave, in the form that `sqlite4_rows_numbers` describes: two numbers for each, and the bytes of all
/// texts and blobs.
final class Values((Int64List, Uint8List) given) {
  this : _numbers = given.$1, _bytes = given.$2;

  final Int64List _numbers;
  final Uint8List _bytes;
  late final Float64List _reals = .sublistView(_numbers);

  /// How many values there are.
  int get length => _numbers.length ~/ 2;

  int kind(int place) => _numbers[2 * place] & 7;

  int integer(int place) => _numbers[2 * place + 1];

  double real(int place) => _reals[2 * place + 1];

  /// The bytes of a text or a blob, as a view on those of all.
  Uint8List bytes(int place) {
    final start = _numbers[2 * place + 1];
    return .sublistView(_bytes, start, start + (_numbers[2 * place] >> 3));
  }
}
