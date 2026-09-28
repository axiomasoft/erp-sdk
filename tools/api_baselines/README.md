# Public SDK API baseline

SDK host 0.1.0 only. Five models extracted by pinned dart_apitool 0.23.2;
index.json binds every model by SHA-256. Models omit machine-local packagePath.

Install tool: `dart pub global activate dart_apitool 0.23.2`.
Refresh only after public API review: `python3 tools/api_baselines/generate.py`.
CLI api-check compares extracted public models conservatively; any delta requires
review. Product host baselines and N-1 CI evidence are external acceptance inputs.
