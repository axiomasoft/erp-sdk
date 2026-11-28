import 'package:axioma_contracts/src/values/ulid.dart';

/// Tenant identifier, distinct from other ULID keys (01 §2; ADR-023).
extension type const OrgId(Ulid value) {}
