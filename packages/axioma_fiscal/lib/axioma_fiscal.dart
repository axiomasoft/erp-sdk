/// axioma_fiscal — фискализация (54-ФЗ, ККТ).
///
/// Единственная точка экспорта пакета: баррел = контракт (канон §3.3).
/// Публичная поверхность появляется в P2+; до тех пор экспортов нет.
library;

export 'src/adapters/ru_ffd/drivers/atol/driver.dart';
export 'src/adapters/ru_ffd/drivers/emulator/emulator.dart';
export 'src/adapters/ru_ffd/tax_bridge/preparer.dart';
export 'src/application/service.dart';
export 'src/domain/device.dart';
export 'src/domain/fiscal.dart';
export 'src/infrastructure/schema.dart';
