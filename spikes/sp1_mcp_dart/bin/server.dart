import 'package:mcp_dart/mcp_dart.dart';
import 'package:sp1_mcp_dart/sp1_mcp_dart.dart';

Future<void> main() async {
  await createServer().connect(StdioServerTransport());
}
