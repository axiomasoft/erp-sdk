# Public SDK API baseline

SDK host 0.1.0 only. Eight models extracted by pinned dart_apitool 0.23.2;
index.json binds every model by SHA-256. Models omit machine-local packagePath. Both regeneration and the CLI extract
from the resolved package graph using the pinned tool’s public analyzer API.
Parameter and declaration order are preserved.

Install tool: `dart pub global activate dart_apitool 0.23.2`.
Resolve the workspace with the pinned Flutter SDK before refreshing.
Refresh only after public API review: `python3 tools/api_baselines/generate.py`.
CLI api-check compares extracted public models conservatively; any delta requires
review. Product host baselines and N-1 CI evidence are external acceptance inputs.
