#!/usr/bin/env python3
"""Read-only repository inventory; emits JSON beside this script."""
import collections
import hashlib
import json
import pathlib
import re
import subprocess

ROOT = pathlib.Path(__file__).resolve().parents[3]
OUT = pathlib.Path(__file__).resolve().parent


def git(*args):
    return subprocess.check_output(['git', *args], cwd=ROOT, text=True)


def package_files(base, section):
    return sorted(p for p in (base / section).rglob('*.dart')
                  if not p.name.endswith(('.g.dart', '.freezed.dart')))


packages = []
edges = collections.Counter()
ast = json.loads(subprocess.check_output([
    'dart', '--packages=' + str(ROOT / '.dart_tool/package_config.json'),
    str(OUT / 'collect_imports.dart')], cwd=ROOT, text=True))
if ast['parse_diagnostics']:
    raise RuntimeError('AST parse diagnostics: ' + repr(ast['parse_diagnostics']))
(OUT / 'imports-ast.json').write_text(json.dumps(ast, indent=2) + '\n')
for group in ('packages', 'contracts'):
    for base in sorted((ROOT / group).glob('axioma_*')):
        if not (base / 'pubspec.yaml').is_file():
            continue
        lib, tests = package_files(base, 'lib'), package_files(base, 'test')
        sizes = [(len(p.read_text().splitlines()), str(p.relative_to(ROOT))) for p in lib]
        imports = collections.Counter(ast['imports'][base.name])
        parts = []
        for p in lib:
            code = p.read_text()
            parts.extend((str(p.relative_to(ROOT)), s) for s in re.findall(r"^part\s+['\"]([^'\"]+)", code, re.M))
        for dep, count in imports.items():
            if dep.startswith('axioma_') and dep != base.name:
                edges[base.name, dep] += count
        packages.append(dict(name=base.name, path=str(base.relative_to(ROOT)),
            lib_files=len(lib), lib_loc=sum(n for n, _ in sizes),
            test_files=len(tests), test_loc=sum(len(p.read_text().splitlines()) for p in tests),
            largest_files=[{'lines': n, 'path': p} for n, p in sorted(sizes, reverse=True)[:5]],
            imports=dict(sorted(imports.items())), parts=parts))

source_paths = sorted(p for group in ('packages', 'contracts', 'tools', 'tool', 'examples', '.github')
                      for p in (ROOT / group).rglob('*') if p.is_file()
                      and not any(s in {'.dart_tool', 'build', 'coverage', '.git', 'node_modules'} for s in p.parts)
                      and p.suffix in {'.dart', '.yaml', '.sh', '.py'})
digest = hashlib.sha256()
for p in source_paths:
    digest.update(str(p.relative_to(ROOT)).encode() + b'\0' + p.read_bytes() + b'\0')
changes = collections.Counter(p for p in git('log', '-100', '--format=', '--name-only', '--', 'packages', 'contracts', 'tools', 'tool', '.github').splitlines() if p)
inventory = dict(head=git('rev-parse', 'HEAD').strip(), branch=git('branch', '--show-current').strip(),
    import_scan_method='analyzer AST ImportDirective/ExportDirective, primary URI, generated files excluded',
    status=git('status', '--short'), source_digest_sha256=digest.hexdigest(), hashed_files=len(source_paths),
    packages=packages, import_edges=[{'from': a, 'to': b, 'directives': n} for (a, b), n in sorted(edges.items())],
    changes_last_100_commits=[{'path': p, 'commits': n} for p, n in changes.most_common(35)])
(OUT / 'inventory.json').write_text(json.dumps(inventory, ensure_ascii=False, indent=2) + '\n')
print(json.dumps({'packages': len(packages), 'lib_files': sum(p['lib_files'] for p in packages),
    'lib_loc': sum(p['lib_loc'] for p in packages), 'test_files': sum(p['test_files'] for p in packages),
    'test_loc': sum(p['test_loc'] for p in packages), 'source_digest': digest.hexdigest()}, indent=2))
