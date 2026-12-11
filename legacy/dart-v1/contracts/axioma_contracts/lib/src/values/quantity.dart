import 'package:axioma_contracts/src/values/money.dart';
import 'package:meta/meta.dart';

/// Signed quantity in billionths of the indicated unit.
@immutable
final class Quantity implements Comparable<Quantity> {
  /// Constructs a quantity; unit dictionaries belong to the data layer.
  const Quantity(this.valueNano, this.unitCode);

  /// Quantity multiplied by 10^9.
  final int valueNano;

  /// Unit of measure code.
  final String unitCode;

  /// Adds quantities with the same unit, preserving int64 precision.
  Quantity operator +(Quantity other) {
    _guard(other, '+');
    return Quantity(
      checkedToInt(
        BigInt.from(valueNano) + BigInt.from(other.valueNano),
      ),
      unitCode,
    );
  }

  /// Subtracts quantities with the same unit, preserving int64 precision.
  Quantity operator -(Quantity other) {
    _guard(other, '-');
    return Quantity(
      checkedToInt(
        BigInt.from(valueNano) - BigInt.from(other.valueNano),
      ),
      unitCode,
    );
  }

  @override
  int compareTo(Quantity other) {
    _guard(other, 'compareTo');
    return valueNano.compareTo(other.valueNano);
  }

  void _guard(Quantity other, String op) {
    if (unitCode != other.unitCode) {
      throw UnitMismatchError(op, unitCode, other.unitCode);
    }
  }

  @override
  bool operator ==(Object other) =>
      other is Quantity &&
      valueNano == other.valueNano &&
      unitCode == other.unitCode;

  @override
  int get hashCode => Object.hash(valueNano, unitCode);
}

/// Programming error: arithmetic or ordering across units of measure.
final class UnitMismatchError extends Error {
  /// Describes the failed operation and unit codes.
  UnitMismatchError(this.op, this.left, this.right);

  /// Failed operation.
  final String op;

  /// Left unit code.
  final String left;

  /// Right unit code.
  final String right;
}
