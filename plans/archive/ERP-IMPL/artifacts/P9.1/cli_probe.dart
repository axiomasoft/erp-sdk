import 'dart:io';
import 'package:axioma_cli/axioma_cli.dart';
Future<void> main() async {
 final temp = Directory.systemTemp.createTempSync('p91-cli-probe-');
 final module = Directory('${temp.path}/plg_demo');
 try {
  createModule(module, 'plg_demo', sdkPath: Directory('contracts').absolute.path);
  final proc = await Process.run(Platform.resolvedExecutable, ['pub','get','--offline'],workingDirectory:module.path);
  print('resolve exit ${proc.exitCode}');
  await checkModuleApi(module,host:'0.1.0',sdkRoot:Directory('contracts'),baselines:Directory('tools/api_baselines'));
  print('API PASS');
 } catch(e,st) { print(e); print(st); exitCode=1; }
 finally { temp.deleteSync(recursive:true); }
}
