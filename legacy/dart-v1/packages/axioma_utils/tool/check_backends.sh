#!/usr/bin/env bash
set -euo pipefail
# Run from the workspace root; compiler output stays in ignored build/.
TASK_UTILS_BACKEND_DIR=build/axioma_utils_backends
mkdir -p "$TASK_UTILS_BACKEND_DIR"
dart run packages/axioma_utils/tool/backend_conformance.dart > "$TASK_UTILS_BACKEND_DIR/native.log"
dart compile wasm packages/axioma_utils/tool/backend_conformance.dart -o "$TASK_UTILS_BACKEND_DIR/conformance.wasm"
cat > "$TASK_UTILS_BACKEND_DIR/run.mjs" <<'JS'
import {readFile} from 'node:fs/promises';
import {compile} from './conformance.mjs';
const module = await compile(await readFile(new URL('./conformance.wasm', import.meta.url)));
const instance = await module.instantiate();
instance.invokeMain();
JS
node "$TASK_UTILS_BACKEND_DIR/run.mjs" > "$TASK_UTILS_BACKEND_DIR/wasm.log"
diff -u "$TASK_UTILS_BACKEND_DIR/native.log" "$TASK_UTILS_BACKEND_DIR/wasm.log"
cat "$TASK_UTILS_BACKEND_DIR/native.log"
if dart compile js packages/axioma_utils/tool/backend_conformance.dart -o "$TASK_UTILS_BACKEND_DIR/rejected.js" > "$TASK_UTILS_BACKEND_DIR/dart2js.log" 2>&1; then
  cat "$TASK_UTILS_BACKEND_DIR/dart2js.log"
  echo 'Unexpected dart2js support for the int64 conformance program' >&2
  exit 1
fi
grep -Fq "can't be represented exactly in JavaScript" "$TASK_UTILS_BACKEND_DIR/dart2js.log"
echo 'native/wasm byte parity PASS; dart2js int64 conformance rejected'
