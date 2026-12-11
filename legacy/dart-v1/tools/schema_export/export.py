#!/usr/bin/env python3
"""Compose and dump both SDK dialects using disposable local databases."""
import argparse
from contextlib import ExitStack
import os
import re
from pathlib import Path
import subprocess
import tempfile
import uuid

ROOT = Path(__file__).resolve().parents[2]


def export(output):
    database = 'axioma_schema_' + uuid.uuid4().hex
    runtime_role = database + '_runtime'
    env = dict(os.environ, PGHOST='127.0.0.1')
    env.setdefault('PGPORT', '55452')
    env.setdefault('PGUSER', 'axioma_test')
    env.setdefault('PGPASSWORD', 'axioma_local_test')

    def run(*args, capture=False):
        return subprocess.run(args, cwd=ROOT, env=env, check=True,
                              stdout=subprocess.PIPE if capture else None, text=True).stdout

    with ExitStack() as fixture:
        tmp = fixture.enter_context(tempfile.TemporaryDirectory(prefix='axioma-schema-'))
        sqlite = Path(tmp) / 'schema.db'
        run('createuser', '--no-login', runtime_role)
        fixture.callback(run, 'dropuser', runtime_role)
        run('createdb', '--template=template0', database)
        fixture.callback(run, 'dropdb', database)
        # Match the SDK's PostgreSQL host fixture before it narrows temporal ACLs.
        run('psql', '-X', '--set=ON_ERROR_STOP=1', '--dbname', database, '--command',
            'ALTER DEFAULT PRIVILEGES GRANT SELECT, INSERT, UPDATE, DELETE, '
            f'REFERENCES ON TABLES TO "{runtime_role}"')
        run('dart', 'run', 'tools/schema_export/bin/compose.dart', sqlite, database)
        sqlite_ddl = run('sqlite3', '-batch', '-readonly', sqlite, '.schema --nosys', capture=True)
        # A fixed psql guard key is only used with our own local CI fixture.
        pg_ddl = run('pg_dump', '--schema-only', '--no-owner',
                     '--restrict-key=axiomaSdkCi', database, capture=True)
        pg_ddl = pg_ddl.replace(runtime_role, 'axioma_runtime')
    versions = re.findall(r'^-- Dumped (?:from database|by pg_dump) version (\d+)', pg_ddl, re.M)
    if len(versions) != 2 or versions[0] != versions[1]:
        raise RuntimeError('Use pg_dump from the PostgreSQL server major version')
    lines = [line for line in pg_ddl.splitlines(keepends=True)
             if not line.startswith(('-- Dumped from database version ', '-- Dumped by pg_dump version '))]
    output.mkdir(parents=True, exist_ok=True)
    (output / 'sqlite.sql').write_text(sqlite_ddl, encoding='utf-8')
    (output / 'postgres.sql').write_text(''.join(lines), encoding='utf-8')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path)
    export(parser.parse_args().output)
