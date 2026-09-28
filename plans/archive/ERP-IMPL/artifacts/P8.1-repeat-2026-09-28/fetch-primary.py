"""Capture deterministic primary-source responses for P8.1; no product writes."""
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
from urllib.request import Request, urlopen
from datetime import datetime, timezone
import hashlib, json, time

out=Path(__file__).resolve().parent / 'sources'
out.mkdir(exist_ok=True)
pins={'mcp_dart':'2.2.2','dart_mcp':'0.5.2','drift':'2.34.2','drift_dev':'2.34.5','drift_postgres':'1.3.1','sqlite3':'3.5.0','postgres':'3.5.12','kiri_check':'1.3.1','cryptography_plus':'3.0.0','riverpod':'3.4.1','flutter_riverpod':'3.4.1','melos':'7.8.2','very_good_analysis':'10.3.0','analyzer':'14.1.0','analysis_server_plugin':'0.3.20','custom_lint':'0.8.1','custom_lint_builder':'0.8.1','go_router':'17.3.0','freezed':'3.2.5','freezed_annotation':'3.1.0','uuid':'4.5.3','decimal':'3.2.4','reactive_forms':'18.2.2','expressions':'0.2.5+3','cryptography':'2.9.0','sqlcipher_flutter_libs':'0.7.0+eol','sqlite3_flutter_libs':'0.6.0+eol','glados':'1.1.7','benchmark_harness':'2.4.0','cli_util':'0.5.0'}
jobs=[(f'pub-{p}.json',f'https://pub.dev/api/packages/{p}') for p in pins]
jobs += [(f'changelog-{p}.html',f'https://pub.dev/packages/{p}/changelog') for p in ['drift','sqlite3','riverpod','melos','custom_lint','analysis_server_plugin']]
jobs += [('syncfusion-community.html','https://www.syncfusion.com/products/communitylicense'),('syncfusion-sales.html','https://www.syncfusion.com/sales/communitylicense'),('drift-encryption.html','https://drift.simonbinder.eu/platforms/encryption/'),('sqlcipher-readme.html','https://pub.dev/packages/sqlcipher_flutter_libs'),('otel-status.html','https://opentelemetry.io/docs/languages/'),('otel-dart-blog.html','https://opentelemetry.io/blog/2026/dart-flutter-opentelemetry/'),('flutter-releases-linux.json','https://storage.googleapis.com/flutter_infra_release/flutter/releases/releases_linux.json'),('postgres-versioning.html','https://www.postgresql.org/support/versioning/'),('analyzer-plugins.html','https://dart.dev/tools/analyzer-plugins')]
def fetch(job):
 name,url=job
 for attempt in range(3):
  try:
   with urlopen(Request(url,headers={'User-Agent':'ERP-IMPL-P8.1-primary-recheck/1.0'}),timeout=45) as r:
    raw=r.read(); rec={'file':name,'url':url,'resolved_url':r.url,'status':r.status,'checked_at':datetime.now(timezone.utc).isoformat(),'headers':dict(r.headers),'sha256':hashlib.sha256(raw).hexdigest(),'bytes':len(raw)}
   (out/name).write_bytes(raw)
   return rec
  except Exception as e:
   if attempt==2:return {'file':name,'url':url,'error':str(e),'checked_at':datetime.now(timezone.utc).isoformat()}
   time.sleep(1)
with ThreadPoolExecutor(max_workers=8) as ex: captures=list(ex.map(fetch,jobs))
(out/'manifest.json').write_text(json.dumps(captures,ensure_ascii=False,indent=2)+'\n')
summary={}
for p,pin in pins.items():
 f=out/f'pub-{p}.json'
 if not f.exists():summary[p]={'error':'capture missing'};continue
 d=json.loads(f.read_text());versions=d.get('versions',[]);pinned=next((v for v in versions if v['version']==pin),None)
 summary[p]={'historical_pin':pin,'pinned_exists':pinned is not None,'latest':d['latest'],'pinned':pinned}
(out/'package-summary.json').write_text(json.dumps(summary,ensure_ascii=False,indent=2)+'\n')
print(json.dumps({'captures':len(captures),'failed':[c for c in captures if 'error' in c],'packages':{p:{'pin':v.get('historical_pin'),'exists':v.get('pinned_exists'),'latest':v.get('latest',{}).get('version')} for p,v in summary.items()}},ensure_ascii=False))
