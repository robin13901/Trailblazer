// German formatting + parsing for refuel / odometer entries (OdoStat merge).
//
// Trailblazer does not depend on `intl`; these helpers are pure Dart so the
// whole app keeps one German number style (comma decimal, dot thousands) — the
// same convention as `region_coverage.dart`. Dates are stored as packed
// `yyyyMMdd` ints (OdoStat convention) so imported rows map 1:1.

/// Packs [date] into `yyyyMMdd` (time of day is ignored).
int packDate(DateTime date) => date.year * 10000 + date.month * 100 + date.day;

/// Unpacks a `yyyyMMdd` int into a local [DateTime] at midnight.
DateTime unpackDate(int packedDate) => DateTime(
  packedDate ~/ 10000,
  (packedDate % 10000) ~/ 100,
  packedDate % 100,
);

/// `20260905` → `05.09.2026`.
String formatPackedDate(int packedDate) {
  final date = unpackDate(packedDate);
  final day = date.day.toString().padLeft(2, '0');
  final month = date.month.toString().padLeft(2, '0');
  return '$day.$month.${date.year}';
}

/// German grouping of an integer: `168000` → `168.000`, `-1234` → `-1.234`.
String groupThousandsDe(int value) {
  final digits = value.abs().toString();
  final buffer = StringBuffer();
  for (var index = 0; index < digits.length; index++) {
    if (index > 0 && (digits.length - index) % 3 == 0) buffer.write('.');
    buffer.write(digits[index]);
  }
  return value < 0 ? '-$buffer' : buffer.toString();
}

/// German number with [fractionDigits] decimals and thousands grouping:
/// `1234.5` → `1.234,50` (2 digits).
String formatDecimalDe(double value, {int fractionDigits = 2}) {
  final fixed = value.abs().toStringAsFixed(fractionDigits);
  final parts = fixed.split('.');
  final integerPart = groupThousandsDe(int.parse(parts[0]));
  final sign = value < 0 && double.parse(fixed) != 0 ? '-' : '';
  return parts.length == 1
      ? '$sign$integerPart'
      : '$sign$integerPart,${parts[1]}';
}

/// `38.97` → `38,97 €`.
String formatEuro(double value) => '${formatDecimalDe(value)} €';

/// `168000` → `168.000 km`.
String formatKilometers(int value) => '${groupThousandsDe(value)} km';

/// Litres or kWh with unit: `17.1` → `17,10 l` / `17,10 kWh`.
String formatAmount(double value, {required bool electric}) =>
    '${formatDecimalDe(value)} ${electric ? 'kWh' : 'l'}';

/// Unit price: `2.279` → `2,28 €/l` / `€/kWh`.
String formatUnitPrice(double value, {required bool electric}) =>
    '${formatDecimalDe(value)} €/${electric ? 'kWh' : 'l'}';

/// Parses a German-style decimal typed by the user: `38,97`, `1.234,5`,
/// `38.97` (a lone dot with ≤ 2 trailing digits is read as the decimal
/// separator). Returns null for empty or invalid input.
double? parseDecimalDe(String raw) {
  var text = raw.trim();
  if (text.isEmpty) return null;
  if (text.contains(',')) {
    text = text.replaceAll('.', '').replaceAll(',', '.');
  } else if (RegExp(r'^\d+\.\d{1,2}$').hasMatch(text)) {
    // "38.97" — decimal point, keep as is.
  } else {
    text = text.replaceAll('.', ''); // "1.234" thousands grouping
  }
  return double.tryParse(text);
}

/// Parses a whole number of kilometres typed by the user: `168.000`,
/// `168000`. Returns null for empty / invalid / fractional input.
int? parseKilometers(String raw) {
  final text = raw.trim().replaceAll('.', '').replaceAll(' ', '');
  if (text.isEmpty) return null;
  return int.tryParse(text);
}

/// Consumption per 100 km: `6.54` → `6,5 l/100 km` / `6,5 kWh/100 km`.
String formatConsumption(double value, {required bool electric}) =>
    '${formatDecimalDe(value, fractionDigits: 1)} '
    '${electric ? 'kWh' : 'l'}/100 km';

/// Rounded kilometres for computed (fractional) distances: `1234.6` →
/// `1.235 km`.
String formatKilometersRounded(double value) => formatKilometers(value.round());
