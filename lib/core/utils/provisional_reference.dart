/// Provisional references, for farmers who register without an RSBSA number.
///
/// `PROV-` followed by six digits, e.g. `PROV-000001`. AgriSense issues one at
/// registration so the account has something the farmer and the staff can
/// quote until the Municipal Agriculture Office enrols them in the RSBSA.
///
/// It is **not** an RSBSA number and nothing may treat it as one: it is never
/// validated or formatted with `Rsbsa`, never sent to `lookup_rsbsa`, and it
/// cannot be used to verify an account. This file deliberately does not depend
/// on `rsbsa.dart`.
///
/// Where the number comes from: `public.provisional_reference_seq` in Supabase
/// (migration 006), a counter in the device cache in demo mode. Once issued, a
/// reference is never given to another farmer.
library;

class ProvisionalReference {
  const ProvisionalReference._();

  static const prefix = 'PROV-';

  /// Digits after [prefix].
  static const digitCount = 6;

  /// Highest sequence number that fits in [digitCount] digits.
  static const maxSequence = 999999;

  /// Says what the reference is wherever one is shown.
  static const label = 'Provisional reference — not an RSBSA number';

  /// The same rule as the database check in migration 006.
  static final RegExp _pattern = RegExp(r'^PROV-[0-9]{6}$');

  static bool isValid(String? value) =>
      value != null && _pattern.hasMatch(value);

  /// `7` → `PROV-000007`. Throws a [RangeError] for a sequence number that
  /// does not fit, rather than producing a malformed reference.
  static String format(int sequence) {
    RangeError.checkValueInInterval(sequence, 1, maxSequence, 'sequence');
    return '$prefix${sequence.toString().padLeft(digitCount, '0')}';
  }

  /// `PROV-000007` → `7`; null when [value] is not a provisional reference.
  static int? sequenceOf(String? value) =>
      isValid(value) ? int.parse(value!.substring(prefix.length)) : null;

  /// The reference with its label, for a line of text.
  static String describe(String reference) => '$label: $reference';
}
