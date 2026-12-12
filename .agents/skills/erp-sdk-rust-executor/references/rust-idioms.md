# Rust API idioms

- Accept borrowed inputs when the function only reads them. Return owned values when callers should be able to keep the result independently.
- Derive the traits implied by the value's contract. For example, typed IDs and comparable value types can derive `Eq` and implement hashing if consumers use them as keys.
- Use typed `thiserror` errors. Map them to `axioma_core::ProblemDetails` at the public boundary and reuse the storage adapters' error sanitizers.
- Pass time, IDs and configuration explicitly into domain logic. Tests can use fixed inputs and deterministic seeds.
- Use object-safe ports where runtime dispatch is needed, such as handler registries. Prefer concrete types or generics inside domain logic.
- Use `TryFrom` and checked integer operations for money and quantities. Check for truncation and overflow before a value crosses a storage or wire boundary.
- Follow the existing test fixtures and workspace Clippy allowances. Synchronize concurrent tests on the conditions they exercise.
