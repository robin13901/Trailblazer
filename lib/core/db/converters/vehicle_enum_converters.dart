import 'package:auto_explore/features/vehicles/domain/fuel_type.dart';
import 'package:auto_explore/features/vehicles/domain/propulsion_type.dart';
import 'package:drift/drift.dart';

/// Persists [PropulsionType] as its enum name (TEXT). Values are stable and
/// identical to OdoStat's stored strings.
class PropulsionTypeConverter extends TypeConverter<PropulsionType, String> {
  const PropulsionTypeConverter();

  @override
  PropulsionType fromSql(String fromDb) => PropulsionType.values.byName(fromDb);

  @override
  String toSql(PropulsionType value) => value.name;
}

/// Persists [FuelType] as its enum name (TEXT). Values are stable and
/// identical to OdoStat's stored strings.
class FuelTypeConverter extends TypeConverter<FuelType, String> {
  const FuelTypeConverter();

  @override
  FuelType fromSql(String fromDb) => FuelType.values.byName(fromDb);

  @override
  String toSql(FuelType value) => value.name;
}
