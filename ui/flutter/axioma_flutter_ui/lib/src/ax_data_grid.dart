import 'package:flutter/material.dart';
import 'package:two_dimensional_scrollables/two_dimensional_scrollables.dart';

import 'ax_windowed_grid_source.dart';
import 'money_dto.dart';

/// Virtualized 2D windowed data grid (`80`-row pages, pinned header & footer).
final class AxDataGrid extends StatefulWidget {
  const AxDataGrid({
    required this.fetch,
    required this.columns,
    this.initialFilters,
    super.key,
  });

  final AxGridCall fetch;
  final List<AxJson> columns;
  final AxJson? initialFilters;

  @override
  State<AxDataGrid> createState() => _AxDataGridState();
}

final class _AxDataGridState extends State<AxDataGrid> {
  late final AxWindowedGridSource _source = AxWindowedGridSource(widget.fetch);
  Future<AxJson?>? _page;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    final AxJson? initial = widget.initialFilters;
    if (initial != null) {
      _reset(initial);
    } else {
      _page = _source.page(0);
    }
  }

  void _reset(AxJson filter) {
    _source.reset(filter);
    _index = 0;
    _page = _source.page(0);
  }

  void _move(int i) => setState(() {
        _index = i;
        _page = _source.page(i);
      });

  String _cell(Object? value) {
    if (value is! AxJson) return '';
    if (value['text'] case final String text) return text;
    return MoneyDto.fromJson(value).formatDisplay();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<AxJson?>(
      future: _page,
      builder: (BuildContext context, AsyncSnapshot<AxJson?> snapshot) {
        if (snapshot.hasError) {
          return TextButton(
            onPressed: () => _move(_index),
            child: Text('Retry: ${snapshot.error}'),
          );
        }
        final AxJson? window = snapshot.data;
        if (window == null ||
            window['queryEpoch'] != _source.epoch ||
            snapshot.connectionState != ConnectionState.done) {
          return const SizedBox.shrink();
        }
        final List<AxJson> rows = (window['rows'] as List<Object?>).cast<AxJson>();
        final List<AxJson> footer =
            (window['pinnedFooterRows'] as List<Object?>).cast<AxJson>();
        return Column(
          children: <Widget>[
            SizedBox(
              height: 240,
              child: TableView.builder(
                columnCount: widget.columns.length,
                rowCount: rows.length + footer.length + 1,
                pinnedRowCount: 1,
                trailingPinnedRowCount: footer.length,
                columnBuilder: (_) => const TableSpan(extent: FixedTableSpanExtent(180)),
                rowBuilder: (_) => const TableSpan(extent: FixedTableSpanExtent(32)),
                cellBuilder: (_, TableVicinity pos) {
                  final AxJson column = widget.columns[pos.column];
                  final String data = pos.row == 0
                      ? column['title'] as String
                      : _cell(
                          (pos.row <= rows.length
                              ? rows[pos.row - 1]['cells'] as AxJson
                              : footer[pos.row - 1 - rows.length])[column['key']],
                        );
                  return TableViewCell(child: Text(data));
                },
              ),
            ),
            Row(
              children: <Widget>[
                TextButton(
                  onPressed: _index > 0 ? () => _move(_index - 1) : null,
                  child: const Text('Previous'),
                ),
                TextButton(
                  onPressed: window['cursor'] != null ? () => _move(_index + 1) : null,
                  child: const Text('Next'),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}
