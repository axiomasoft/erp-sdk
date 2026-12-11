# axioma_module_api

Normative module manifest contract: `schema/manifest.schema.json` (JSON Schema
2020-12), `ModuleManifestParser`, immutable `PluginManifest` and typed contribution
views. The parser accepts canonical YAML/JSON and rejects unknown fields.

JSON Schema owns closed structural shapes, target classes and tool tiers. The
parser also checks semantic invariants: SemVer constraints, plugin namespaces,
unique contribution IDs and locale/default consistency. Schema asset references
such as command `params` retain the canonical format; no parallel top-level tools
or abilities vocabulary is introduced. `axioma_plugins/ManifestLoader` delegates
to this owner and preserves its existing public API. D47 is resolved by this diff.

Run `dart test` from this package via the workspace SDK.
