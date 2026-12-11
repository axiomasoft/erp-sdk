# axioma_router

`IntentRouterRegistry` maps object/action intents to host-owned local routes.
Each resolution checks the current tenant, structural capability/entitlement and
PDP decision. Unknown/denied destinations return explicit `NavigationDenied`.
Routes with unsatisfied obligations stay denied until the host action PEP handles
them. Hiding a route is never authorization. `removeRoute` supports owner cleanup.
The product binds allowed resolutions to its navigation framework.

Run `flutter test` from this package or the scoped Melos Flutter runner.
