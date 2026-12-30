import 'package:intl/intl.dart';

/// Centralized formatting helpers (PHP currency, areas, dates, percentages).
class Fmt {
  const Fmt._();

  static final NumberFormat _peso =
      NumberFormat.currency(locale: 'en_PH', symbol: '₱', decimalDigits: 2);
  static final NumberFormat _pesoWhole =
      NumberFormat.currency(locale: 'en_PH', symbol: '₱', decimalDigits: 0);
  static final NumberFormat _pesoCompact =
      NumberFormat.compactCurrency(locale: 'en_PH', symbol: '₱');
  static final NumberFormat _decimal = NumberFormat('#,##0.##', 'en_PH');
  static final NumberFormat _int = NumberFormat('#,##0', 'en_PH');
  static final DateFormat _date = DateFormat('MMM d, yyyy');
  static final DateFormat _dateShort = DateFormat('MMM d');
  static final DateFormat _dateTime = DateFormat('MMM d, yyyy • h:mm a');
  static final DateFormat _monthYear = DateFormat('MMMM yyyy');
  static final DateFormat _monthShort = DateFormat('MMM');

  static String peso(num value) => _peso.format(value);

  /// Short money for tiles and lists: ₱14K, ₱87.6K, ₱540K, ₱1.25M; below
  /// ₱10,000 whole pesos (₱9,000). One list used to mix ₱87,637.80 with ₱540K.
  static String pesoCompact(num value) => value.abs() >= 10000
      ? _pesoCompact.format(value)
      : _pesoWhole.format(value);

  static String number(num value) => _decimal.format(value);

  static String integer(num value) => _int.format(value);

  static String percent(num fraction, {int decimals = 1}) =>
      '${(fraction * 100).toStringAsFixed(decimals)}%';

  static String percentValue(num value, {int decimals = 1}) =>
      '${value.toStringAsFixed(decimals)}%';

  static String area(num hectares) => '${_decimal.format(hectares)} ha';

  static String weightKg(num kg) {
    if (kg >= 1000) return '${_decimal.format(kg / 1000)} t';
    return '${_decimal.format(kg)} kg';
  }

  static String tons(num tons) => '${_decimal.format(tons)} t';

  /// A tonnage written the way a farmer reads it: kilograms below a tonne
  /// ("840 kg"), tonnes from there up ("6.48 t").
  static String weightTons(num tons) => weightKg(tons * 1000);

  static String monthYear(DateTime value) => _monthYear.format(value);

  static String monthShort(DateTime value) => _monthShort.format(value);

  static String date(DateTime? value) =>
      value == null ? '—' : _date.format(value.toLocal());

  static String dateShort(DateTime? value) =>
      value == null ? '—' : _dateShort.format(value.toLocal());

  static String dateTime(DateTime? value) =>
      value == null ? '—' : _dateTime.format(value.toLocal());

  /// Human "in 12 days" / "3 days ago" style relative label.
  static String relativeDays(DateTime? value) {
    if (value == null) return '—';
    final now = DateTime.now();
    final diff = DateTime(value.year, value.month, value.day)
        .difference(DateTime(now.year, now.month, now.day))
        .inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Tomorrow';
    if (diff == -1) return 'Yesterday';
    if (diff > 1) return 'in $diff days';
    return '${diff.abs()} days ago';
  }

  /// A Monday-to-Sunday week as people say it: "Feb 8–14", or "Jan 26 – Feb 1"
  /// across a month. ISO codes ("2027-W06") mean nothing to a farmer.
  static String weekRange(DateTime start) {
    final end = start.add(const Duration(days: 6));
    if (start.month == end.month) {
      return '${DateFormat('MMM d').format(start)}–${end.day}';
    }
    return '${DateFormat('MMM d').format(start)} – ${DateFormat('MMM d').format(end)}';
  }

  /// ISO week label such as "2026-W26" used to bucket harvest peaks.
  static String isoWeekLabel(DateTime date) {
    final week = isoWeekNumber(date);
    return '${date.year}-W${week.toString().padLeft(2, '0')}';
  }

  /// ISO-8601 week number (1–53).
  static int isoWeekNumber(DateTime date) {
    final dayOfYear = int.parse(DateFormat('D').format(date));
    final woy = ((dayOfYear - date.weekday + 10) / 7).floor();
    if (woy < 1) return isoWeekNumber(DateTime(date.year - 1, 12, 31));
    if (woy > 52) {
      final isLong = _isLongIsoYear(date.year);
      if (!isLong) return 1;
    }
    return woy;
  }

  static bool _isLongIsoYear(int year) {
    int p(int y) => (y + (y ~/ 4) - (y ~/ 100) + (y ~/ 400)) % 7;
    return p(year) == 4 || p(year - 1) == 3;
  }
}
