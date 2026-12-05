import 'package:trina_grid_lean/trina_grid.dart';

/// Event issued when the sort state of a column is changed.
class TrinaGridChangeColumnSortEvent extends TrinaGridEvent {
  TrinaGridChangeColumnSortEvent({required this.column, required this.oldSort});

  final TrinaColumn column;

  final TrinaColumnSort oldSort;

  @override
  void handler(TrinaGridStateManager stateManager) {}
}
