import 'dart:convert';
import 'dart:typed_data';

import 'bindings.dart';
import 'numbers.dart';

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

  Uint8List encode(String text) {
    if (this == .utf8) return const Utf8Encoder().convert(text);
    final data = ByteData(2 * text.length);
    final Endian order = this == .utf16le ? .little : .big;
    for (var i = 0; i < text.length; i++) {
      data.setUint16(2 * i, text.codeUnitAt(i), order);
    }
    return .sublistView(data);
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

  /// The value at this place, to compare it.
  Value operator [](int place) => switch (kind(place)) {
    Kind.integer => ._(Kind.integer, integer(place), _noBytes),
    Kind.real => ._(Kind.real, real(place), _noBytes),
    Kind.nothing => ._(Kind.nothing, 0, _noBytes),
    final kind => ._(kind, 0, bytes(place)),
  };
}

final Uint8List _noBytes = Uint8List(0);

/// A value that can be compared with others: its kind, the number that it is, or the bytes that it has.
final class Value._(final int _kind, final num _number, final Uint8List _bytes) {
  /// [value] as SQL sees it in `column = value`. A text may look like a number and the column prefer numbers, or the other way
  /// round. Then SQL converts the value first.
  factory of(Object? value, int affinity, TextEncoding encoding) {
    final converted = switch (value) {
      final String text when affinity >= Affinity.numeric => numberIn(text) ?? text,
      final int number when affinity == Affinity.text => '$number',
      final double number when affinity == Affinity.text => textOf(number),
      _ => value,
    };
    return switch (converted) {
      null => ._(Kind.nothing, 0, _noBytes),
      final int number => ._(Kind.integer, number, _noBytes),
      final double number => ._(Kind.real, number, _noBytes),
      final String text => ._(Kind.text, 0, encoding.encode(text)),
      // Whoever gave it may change it later.
      final Uint8List blob => ._(Kind.blob, 0, .fromList(blob)),
      _ => throw ArgumentError(
        'A column has an int, a double, a String, a Uint8List or null, but no ${value.runtimeType}',
      ),
    };
  }

  bool get isText => _kind == Kind.text;

  /// The rowid that equals it, or null if none can.
  int? get rowid => switch (_kind) {
    Kind.integer => _number.toInt(),
    Kind.real => integerIn(_number.toDouble()),
    _ => null,
  };

  /// Whether SQL's `=` says that the two are equal, or both are NULL.
  bool isEqual(Value other, int collation, TextEncoding encoding) => switch (_kind) {
    Kind.integer ||
    Kind.real => (other._kind == Kind.integer || other._kind == Kind.real) && isSameNumber(_number, other._number),
    Kind.text => other.isText && _isSameText(_bytes, other._bytes, collation, encoding),
    final kind => kind == other._kind && _isSame(_bytes, other._bytes),
  };

  /// A record with these values, in the form that indexes have them.
  static Uint8List recordOf(List<Value> values) {
    final types = BytesBuilder(), body = BytesBuilder(copy: false);
    for (final value in values) {
      switch (value._kind) {
        case Kind.integer:
          types.addByte(6);
          body.add(Uint8List.sublistView(ByteData(8)..setInt64(0, value._number.toInt())));
        case Kind.real:
          types.addByte(7);
          body.add(Uint8List.sublistView(ByteData(8)..setFloat64(0, value._number.toDouble())));
        case Kind.nothing:
          types.addByte(0);
        case final kind:
          types.add(_varint((kind == Kind.text ? 13 : 12) + 2 * value._bytes.length));
          body.add(value._bytes);
      }
    }
    // In front of the types is their size, which counts itself.
    var size = _varint(types.length + 1);
    if (size.length > 1) size = _varint(types.length + size.length);
    return (BytesBuilder(copy: false)
          ..add(size)
          ..add(types.takeBytes())
          ..add(body.takeBytes()))
        .takeBytes();
  }
}

/// A number in groups of seven bits, the highest first. All but the last have the eighth bit set.
Uint8List _varint(int number) {
  final groups = [number & 0x7f];
  for (var rest = number >> 7; rest > 0; rest >>= 7) {
    groups.add(rest & 0x7f | 0x80);
  }
  return .fromList(groups.reversed.toList());
}

bool _isSame(Uint8List one, Uint8List other) {
  if (one.length != other.length) return false;
  for (var i = 0; i < one.length; i++) {
    if (one[i] != other[i]) return false;
  }
  return true;
}

bool _isSameText(Uint8List one, Uint8List other, int collation, TextEncoding encoding) {
  if (collation == Collation.binary) return _isSame(one, other);
  if (encoding != .utf8) {
    // For all others, SQLite turns both into UTF-8.
    return _isSameText(
      TextEncoding.utf8.encode(encoding.decode(one)),
      TextEncoding.utf8.encode(encoding.decode(other)),
      collation,
      .utf8,
    );
  }
  if (collation == Collation.rTrim) return _isSame(_trimmed(one), _trimmed(other));
  if (one.length != other.length) return false;
  for (var i = 0; i < one.length; i++) {
    if (_small(one[i]) != _small(other[i])) return false;
    // What stands behind a zero doesn't count here.
    if (one[i] == 0) return true;
  }
  return true;
}

int _small(int letter) => letter >= 0x41 && letter <= 0x5a ? letter + 0x20 : letter;

Uint8List _trimmed(Uint8List text) {
  var end = text.length;
  while (end > 0 && text[end - 1] == 0x20) {
    end--;
  }
  return .sublistView(text, 0, end);
}
