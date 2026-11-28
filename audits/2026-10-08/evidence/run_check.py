#!/usr/bin/env python3
"""Run one audit check and preserve its command, output and actual exit code."""
import argparse
import datetime
import json
import pathlib
import subprocess
import time

parser = argparse.ArgumentParser()
parser.add_argument('--name', required=True)
parser.add_argument('--cwd', default='.')
parser.add_argument('command', nargs=argparse.REMAINDER)
args = parser.parse_args()
command = args.command[1:] if args.command[:1] == ['--'] else args.command
root = pathlib.Path(__file__).resolve().parents[3]
out = pathlib.Path(__file__).resolve().parent
started = datetime.datetime.now(datetime.timezone.utc).isoformat()
clock = time.monotonic()
with (out / (args.name + '.log')).open('w') as log:
    result = subprocess.run(command, cwd=root / args.cwd, stdout=log, stderr=subprocess.STDOUT)
record = dict(name=args.name, command=command, cwd=args.cwd, started_at=started,
              seconds=round(time.monotonic() - clock, 3), exit_code=result.returncode)
(out / (args.name + '.json')).write_text(json.dumps(record, ensure_ascii=False, indent=2) + '\n')
print(json.dumps(record, ensure_ascii=False))
print((out / (args.name + '.log')).read_text(errors='replace')[-3500:])
raise SystemExit(result.returncode)
