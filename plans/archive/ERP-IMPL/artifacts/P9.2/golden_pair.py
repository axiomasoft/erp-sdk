import pathlib,subprocess,os
root=pathlib.Path.cwd();out=root/'plans/ERP-IMPL/artifacts/P9.2'
for dialect in ('sqlite','postgres'):
 target=out/f'golden-{dialect}.json'
 subprocess.run(['dart','test','test/golden','-r','expanded'],cwd=root/'packages/axioma_tax',env={**os.environ,'DIALECT':dialect,'AXIOMA_GOLDEN_OUTPUT':str(target)},check=True)
assert (out/'golden-sqlite.json').read_bytes()==(out/'golden-postgres.json').read_bytes()
print('PASS: byte-identical amounts and trace hashes, SQLite/PostgreSQL')
