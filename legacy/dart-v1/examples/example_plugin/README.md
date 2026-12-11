# Example plugin

Public SDK-only compiled plugin: declared echo command with Tier-0 MCP metadata,
listener, JSON parameter schema and lifecycle cleanup. Uses axioma_dev_sdk 0.1.0.

Run `dart test` in this directory. Contract tests validate manifest file references;
unit tests verify caller denial, listener cleanup and preserved sample data.
This headless example supplies no AXF/migrations and claims no product acceptance.
