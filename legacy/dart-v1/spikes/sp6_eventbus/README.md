# SP-6 — EventBus delivery and unload

Verdict (2026-09-24): **confirmed within the PoC scope**. Synchronous
in-process delivery continues after a subscriber throws. Asynchronous fan-out
starts all handlers before awaiting them and returns failures separately.
`unload(owner)` deterministically cancels that owner's subscriptions while
other modules keep receiving events. `RecordingEventBus` records deliveries.

From this package directory run `dart pub get --enforce-lockfile`,
`dart analyze --fatal-infos .`, `dart format --output=none --set-exit-if-changed .`,
and `dart test`. Three tests cover delivery, isolation and unload. This PoC
does not implement durable event journal, webhooks or type registry.
