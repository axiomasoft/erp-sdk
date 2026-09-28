import os,pathlib,subprocess
p=pathlib.Path('tools/axioma_lints/lib/main.dart');stat=p.stat()
try:
 os.utime(p,None)
 r=subprocess.run(['strace','-f','-e','trace=openat,unlink,rename','-o','plans/ERP-IMPL/artifacts/P9.1/analyzer-cold.strace','dart','run','melos','exec','-c','4','--scope=axioma_core','--scope=axioma_cli','--scope=axioma_contracts','--scope=example_plugin','--','dart','analyze','--fatal-infos','.'])
 raise SystemExit(r.returncode)
finally:
 os.utime(p,ns=(stat.st_atime_ns,stat.st_mtime_ns))
