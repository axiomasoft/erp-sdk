#!/usr/bin/env python3
"""Prove value and command shrinking with explicit intentional failures."""
import json
import os
import subprocess
import tempfile
with tempfile.NamedTemporaryFile(suffix='.json') as evidence:
    result = subprocess.run(['dart', 'test', 'test/property/support/shrinking_probe.dart', '-r', 'expanded'], env={**os.environ, 'AXIOMA_SHRINK_OUTPUT': evidence.name}, capture_output=True, text=True)
    assert result.returncode != 0, 'intentional defects must fail'
    evidence.seek(0)
    data = json.load(evidence)
    assert data['original_value'] > data['minimal_value'] == 10, data
    assert data['shrink_attempts'] > 0, data
    assert data['original_commands'] > data['minimal_commands'] == 3, data
    print(json.dumps(data, sort_keys=True))
