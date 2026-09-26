# axioma_plugins

Org-scoped plugin loading and activation. `PluginRegistry` takes an
`ActivationStore`, host `CompatGate` and `ContributionDispatcher`; instantiate
these against the selected organization's catalogs. The activation port reads
both `ext_plugin` and `ext_plugin_org` flags from data. Missing rows must return
`PluginActivation(installed: false, enabled: false)`.

`CompiledRegistry` consumes statically linked `CompiledPlugin` entries from the
build-time registry. Handlers use `extensionPoint:key` bindings. Commands use
`CommandSpec<Object?, Object?>`; subscriptions use `EventHandler`. Data, UI,
router, event publication and MCP owners supply `ContributionTarget` adapters.
Each adapter must enforce its typed payload contract, register under the supplied
owner and implement idempotent cleanup, including partially failed registration.
MCP owners must consume the same command specification and declared tier.

Unknown fields are rejected. Manifest lane or product/profile incompatibility
returns `disabled` and does not stop startup. Duplicate IDs, keys, missing handlers
and undeclared handlers are registration errors. `PermissionEnforcement.require`
returns the shared `PermissionFailure` for undeclared entity/event/tool/ability
operations; it does not implement user authorization (the PDP owns that).

Unload cleans every touched adapter. If an adapter cannot clean up, other adapters
are still cleaned, its owner stays reserved, and a later `unload(key)` retries the
remaining cleanup. Loading that key again before cleanup finishes is rejected.

The normative schema package `axioma_module_api` is currently empty. P5.1's
explicit fallback validates document `03_Developer_SDK_and_Module_Platform.md`
§2.1 and §3 inside `ManifestLoader`; D47 records the required source-owner
follow-up. Replace this fallback with the module_api validator when published.
