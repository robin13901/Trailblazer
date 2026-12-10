import 'package:auto_explore/features/vehicles/domain/entry_formatting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('packed dates', () {
    test('pack / unpack round-trip', () {
      expect(packDate(DateTime(2026, 9, 5, 18, 30)), 20260905);
      expect(unpackDate(20260905), DateTime(2026, 9, 5));
      expect(packDate(unpackDate(20210204)), 20210204);
    });

    test('formats as dd.MM.yyyy', () {
      expect(formatPackedDate(20260905), '05.09.2026');
      expect(formatPackedDate(20261231), '31.12.2026');
    });
  });

  group('numbers', () {
    test('thousands grouping', () {
      expect(groupThousandsDe(0), '0');
      expect(groupThousandsDe(999), '999');
      expect(groupThousandsDe(1000), '1.000');
      expect(groupThousandsDe(168000), '168.000');
      expect(groupThousandsDe(1234567), '1.234.567');
      expect(groupThousandsDe(-1234), '-1.234');
    });

    test('decimals with comma and grouping', () {
      expect(formatDecimalDe(38.97), '38,97');
      expect(formatDecimalDe(1234.5), '1.234,50');
      expect(formatDecimalDe(0), '0,00');
      expect(formatDecimalDe(2.279, fractionDigits: 3), '2,279');
      expect(formatDecimalDe(-0.001), '0,00');
      expect(formatDecimalDe(-12.5), '-12,50');
    });

    test('units', () {
      expect(formatEuro(38.97), '38,97 €');
      expect(formatKilometers(168000), '168.000 km');
      expect(formatAmount(17.1, electric: false), '17,10 l');
      expect(formatAmount(30, electric: true), '30,00 kWh');
      expect(formatUnitPrice(2.279, electric: false), '2,28 €/l');
      expect(formatUnitPrice(0.4, electric: true), '0,40 €/kWh');
    });
  });

  group('parsing user input', () {
    test('German decimals', () {
      expect(parseDecimalDe('38,97'), 38.97);
      expect(parseDecimalDe(' 1.234,5 '), 1234.5);
      expect(parseDecimalDe('38.97'), 38.97);
      expect(parseDecimalDe('1.234'), 1234);
      expect(parseDecimalDe('17'), 17);
      expect(parseDecimalDe(''), isNull);
      expect(parseDecimalDe('abc'), isNull);
    });

    test('kilometres', () {
      expect(parseKilometers('168.000'), 168000);
      expect(parseKilometers('168000'), 168000);
      expect(parseKilometers(''), isNull);
      expect(parseKilometers('12,5'), isNull);
    });
  });
}
