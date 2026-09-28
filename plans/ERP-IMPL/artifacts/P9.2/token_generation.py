import hashlib,pathlib,subprocess
root=pathlib.Path.cwd();pkg=root/'packages/axioma_ui'
files=list((pkg/'lib/theme/generated').glob('*.dart'))
before={p:p.read_bytes() for p in files}
try:
 for i in range(2):
  subprocess.run(['dart','run','tool/generate_tokens.dart'],cwd=pkg,check=True)
  assert all(p.read_bytes()==b for p,b in before.items()),'token generator drift'
  print(f'run {i+1}: unchanged generated files; '+str({str(p.relative_to(root)):hashlib.sha256(b).hexdigest() for p,b in before.items()}))
finally:
 for p,b in before.items():
  if p.read_bytes()!=b:p.write_bytes(b)
