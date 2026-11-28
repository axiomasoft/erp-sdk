import 'package:axioma_ui/catalog/data_catalog.dart';

/// RFC 4180 cells; spreadsheet formula markers are neutralized on export.
final class CsvPrintAdapter implements AxExportAdapter {
  /// Creates a csv print adapter from host inputs.
  const CsvPrintAdapter({required this.osPrint});

  /// Injected platform print operation; no PDF/XLSX capability is implied.
  final Future<void> Function(CatalogTable page) osPrint;
  @override
  String csv(CatalogTable page) {
    String cell(String value) {
      final safe = RegExp(r'^\s*[=+@-]').hasMatch(value) ? "'$value" : value;
      return '"${safe.replaceAll('"', '""')}"';
    }

    final lines = [
      page.columns.map((c) => cell(c.label)).join(','),
      for (final row in page.rows)
        page.columns.map((c) => cell(row[c.key] ?? '')).join(','),
    ];
    return '${lines.join('\r\n')}\r\n';
  }

  @override
  Future<void> print(CatalogTable page) => osPrint(page);
}
