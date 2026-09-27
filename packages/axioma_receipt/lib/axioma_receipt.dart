/// axioma_receipt — печать чеков (ESC/POS).
///
/// Единственная точка экспорта пакета: баррел = контракт (канон §3.3).
/// Публичная поверхность появляется в P2+; до тех пор экспортов нет.
library;

export 'src/dispatcher.dart';
export 'src/receipt.dart';
