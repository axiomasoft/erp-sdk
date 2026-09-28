#!/usr/bin/env bash
set -euo pipefail

if (( $# < 3 )); then
  echo 'Usage: launch-session.sh <gpt-6-sol|gpt-6-astra> <medium|high|xhigh> <plan-exec|plan-run|plan-design|plan-audit> ERP-IMPL [item...]' >&2
  exit 2
fi

model=$1
effort=$2
command=$3
shift 3

case "$model/$effort" in
  gpt-6-sol/medium|gpt-6-sol/high|gpt-6-astra/high|gpt-6-astra/xhigh) ;;
  *) echo "Unsupported ERP-IMPL route: $model/$effort" >&2; exit 2 ;;
esac
case "$command" in
  plan-exec|plan-run|plan-design|plan-audit) ;;
  *) echo "Unsupported Task command: $command" >&2; exit 2 ;;
esac
if [[ ${1-} != ERP-IMPL ]]; then
  echo 'Expected plan ID ERP-IMPL' >&2
  exit 2
fi

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo_dir=$(cd -- "$script_dir/../.." && pwd)
exec codex -C "$repo_dir" -m "$model" -c "model_reasoning_effort=\"$effort\"" -a never -s danger-full-access "\$ task:$command $*"
