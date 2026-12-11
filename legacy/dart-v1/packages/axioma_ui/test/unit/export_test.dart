import 'package:axioma_ui/axioma_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'CSV escapes delimiters/newlines/quotes and neutralizes spreadsheet formulas',
    () async {
      final page = CatalogTable(
        columns: [const CatalogColumn('a', 'Value')],
        rows: [
          {'a': 'comma, "quote"\nline'},
          {'a': '=SUM(A1)'},
          {'a': ' @cmd'},
        ],
        offset: 0,
        totalRows: 3,
      );
      var printed = false;
      final adapter = CsvPrintAdapter(
        osPrint: (actual) async {
          expect(actual, page);
          printed = true;
        },
      );
      final csv = adapter.csv(page);
      expect(csv, contains('"comma, ""quote""\nline"'));
      expect(csv, contains("\"'=SUM(A1)\""));
      expect(csv, contains("\"' @cmd\""));
      await adapter.print(page);
      expect(printed, true);
    },
  );
}
