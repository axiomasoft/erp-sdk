#!/usr/bin/env python3
"""Generate declarations from a reviewed official SDK; never call the device."""

import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile


def main():
    owner = Path(__file__).resolve().parent.parent
    header = Path(os.environ.get('ATOL_DTO_HEADER', ''))
    version = os.environ.get('ATOL_DTO_VERSION')
    expected = os.environ.get('ATOL_DTO_HEADER_SHA256', '')
    if (version != '10.10.9.0' or not header.is_absolute()
            or header.name != 'libfptr10.h' or not header.is_file()):
        raise SystemExit('Set ATOL_DTO_VERSION=10.10.9.0 and an absolute '
                         'ATOL_DTO_HEADER pointing to the official libfptr10.h.')
    digest = hashlib.sha256(header.read_bytes()).hexdigest()
    if len(expected) != 64 or digest != expected.lower():
        raise SystemExit('ATOL_DTO_HEADER_SHA256 must match the reviewed header.')
    generator = owner / 'tool/bindings_generator'
    subprocess.run(['dart', 'pub', 'get', '--enforce-lockfile'],
                   cwd=generator, check=True)
    output = owner / 'lib/src/adapters/ru_ffd/drivers/atol/bindings.g.dart'
    compiler_include = subprocess.check_output(
        ['gcc', '-print-file-name=include'], text=True).strip()
    if not (Path(compiler_include) / 'stddef.h').is_file():
        raise SystemExit('Install the platform C development headers.')
    with tempfile.TemporaryDirectory(prefix='axioma-atol-') as temporary:
        temporary = Path(temporary)
        generated = temporary / 'bindings.g.dart'
        config = temporary / 'ffigen.json'
        config.write_text(json.dumps({
            'name': 'AtolBindings',
            'description': 'Generated from the reviewed official ATOL DTO header.',
            'output': str(generated),
            # Import wchar_t's platform definition for this vendor C header.
            'compiler-opts': ['-isystem', compiler_include,
                              '-include', 'stddef.h'],
            # Wide string macros are unsupported by ffigen; never emit their
            # incorrectly truncated values. Runtime settings use JSON instead.
            'macros': {'exclude': ['LIBFPTR_SETTING_.*']},
            'headers': {'entry-points': [str(header)],
                        'include-directives': [str(header)]},
        }), encoding='utf-8')
        subprocess.run(['dart', 'run', 'ffigen', '--config', str(config)],
                       cwd=generator, check=True)
        contents = generated.read_bytes()
        if not contents:
            raise SystemExit('Generator returned an empty file.')
        if b'libfptr_create(' not in contents or b'libfptr_process_json(' not in contents:
            raise SystemExit('Generator did not emit the required native API.')
        output.parent.mkdir(parents=True, exist_ok=True)
        staged = output.with_suffix('.dart.tmp')
        staged.write_bytes(contents)
        staged.replace(output)
        output.with_suffix('.provenance.json').write_text(json.dumps({
            'sdkVersionDeclared': version,
            'headerSha256': digest,
            'generator': 'ffigen 20.1.1',
            'generatedSha256': hashlib.sha256(contents).hexdigest(),
            'nativeAbiVerified': False,
            'hardwareVerified': False,
        }, indent=2) + '\n', encoding='utf-8')
    print(f'Generated {output}; native ABI and hardware checks remain pending.')


if __name__ == '__main__':
    main()
