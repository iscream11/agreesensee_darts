import 'package:flutter/widgets.dart';

/// Form values copied from an RSBSA record, kept so they can be taken back.
///
/// A record belongs to one RSBSA number. When the number on a registration form
/// changes or is cleared, values still exactly as copied must not stay behind:
/// they would be saved under another number, or on an account that has only a
/// provisional reference. Values someone has since edited are theirs and stay.
class RecordFills {
  final _fills = <void Function()>[];

  /// Copies [value] into a field and remembers what it held before.
  void add<T>({
    required T Function() read,
    required void Function(T value) write,
    required T value,
  }) {
    final before = read();
    write(value);
    _fills.add(() {
      if (read() == value) write(before);
    });
  }

  /// [add] for a text field.
  void text(TextEditingController field, String value) => add<String>(
        read: () => field.text,
        write: (v) => field.text = v,
        value: value,
      );

  /// Puts every field that was not edited back to what it held before.
  /// Returns false when nothing had been copied.
  bool undo() {
    if (_fills.isEmpty) return false;
    for (final restore in _fills.reversed) {
      restore();
    }
    _fills.clear();
    return true;
  }
}
