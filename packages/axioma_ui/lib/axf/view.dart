import 'package:axioma_ui/axf/blocks.dart';
import 'package:axioma_ui/axf/compiler.dart';
import 'package:axioma_ui/catalog/adapters/chart_fl.dart';
import 'package:axioma_ui/theme/generated/ax_tokens.dart';
import 'package:flutter/material.dart';
import 'package:reactive_forms/reactive_forms.dart';

/// Product-owned localization; AXF labels are locale maps, not Dart callbacks.
typedef AxfLabelResolver = String Function(Object? label, String nodeId);

/// Semantic form controls over host-owned state. Unknown nodes retain the
/// screen.
final class AxfFormView extends StatelessWidget {
  /// Renders an owned compilation with product localization and action
  /// handling.
  const AxfFormView({
    required this.compiled,
    required this.onAction,
    required this.unknownNodeLabel,
    required this.resolveLabel,
    required this.actionLabels,
    super.key,
    this.blockData = const {},
  });

  /// Values resolved by the host's governed metric/explanation callbacks.
  final Map<String, AxfBlockData> blockData;

  /// Owned form state and prevalidated rules.
  final CompiledAxf compiled;

  /// Dispatches an action through the host command boundary.
  final Future<void> Function(String action) onAction;

  /// Localizes a visible fallback for unsupported nodes.
  final String Function(String node) unknownNodeLabel;

  /// Resolves locale maps without executable module callbacks.
  final AxfLabelResolver resolveLabel;

  /// Localized action labels keyed by stable action ID.
  final Map<String, Object?> actionLabels;
  @override
  Widget build(BuildContext context) => ReactiveForm(
    formGroup: compiled.form,
    child: StreamBuilder<Map<String, dynamic>?>(
      stream: compiled.form.valueChanges,
      builder: (context, _) => SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final block in compiled.blocks)
              _block(context, block, blockData[block.id]),
            for (final field in compiled.fields.entries)
              if (compiled.visible(field.value))
                ReactiveTextField<dynamic>(
                  formControlName: field.key,
                  valueAccessor: _accessor(field.value),
                  keyboardType: _keyboard(field.value),
                  readOnly: compiled.readonly(field.value),
                  decoration: InputDecoration(
                    labelText: resolveLabel(field.value['label'], field.key),
                  ),
                ),
            for (final entry in compiled.tables.entries)
              for (final control
                  in (compiled.form.control(entry.key) as FormArray<dynamic>)
                      .controls)
                if (control is FormGroup)
                  ReactiveForm(
                    formGroup: control,
                    child: Row(
                      children: [
                        for (final column in entry.value.entries)
                          Expanded(
                            child: ReactiveTextField<dynamic>(
                              formControlName: column.key,
                              valueAccessor: _accessor(column.value),
                              keyboardType: _keyboard(column.value),
                              readOnly: column.value['readonly'] == true,
                              decoration: InputDecoration(
                                labelText: resolveLabel(
                                  column.value['label'],
                                  column.key,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
            for (final entry in compiled.footers.entries)
              for (final footer in entry.value)
                Text(
                  '${resolveLabel(footer.label, entry.key)}: '
                  '${compiled.footerValue(footer) ?? ''}',
                ),
            for (final action in compiled.actions.entries.where(
              (entry) => compiled.actionRoles.containsKey(entry.key),
            ))
              if (compiled.actionRoles[action.key] == 'primary')
                FilledButton(
                  onPressed: action.value ? () => onAction(action.key) : null,
                  child: Text(
                    resolveLabel(actionLabels[action.key], action.key),
                  ),
                )
              else
                TextButton(
                  onPressed: action.value ? () => onAction(action.key) : null,
                  child: Text(
                    resolveLabel(actionLabels[action.key], action.key),
                  ),
                ),
            for (final unknown in compiled.fallbacks)
              Semantics(
                label: unknownNodeLabel(unknown),
                child: Text(unknownNodeLabel(unknown)),
              ),
          ],
        ),
      ),
    ),
  );

  Widget _block(BuildContext context, AxfBlock block, AxfBlockData? data) {
    final children = switch ((block.kind, data)) {
      (
        AxfBlockKind.signal || AxfBlockKind.kpi || AxfBlockKind.anomaly,
        final AxfSignalData value,
      ) =>
        <Widget>[Text(value.label), Text(value.value), Text(value.comparison)],
      (AxfBlockKind.empty || AxfBlockKind.error, final AxfGuidanceData value) =>
        <Widget>[
          Text(value.title),
          Text(value.message),
          TextButton(
            onPressed: compiled.actions[value.action] == true
                ? () => onAction(value.action)
                : null,
            child: Text(value.nextStep),
          ),
        ],
      (AxfBlockKind.asynchronous, final AxfAsyncData value) => <Widget>[
        Text(value.status),
        Text(value.eta),
        for (final entry in value.history) Text(entry),
      ],
      (AxfBlockKind.narrative, final AxfNarrativeData value) => <Widget>[
        Text(value.what),
        Text(value.why),
        Text(value.check),
      ],
      (AxfBlockKind.chart, final AxfSeriesData value) => <Widget>[
        SizedBox(
          height: Theme.of(context).extension<AxTokens>()!.chartHeight,
          child: const FlChartAdapter().build(
            value.points,
            semanticLabel: value.label,
          ),
        ),
      ],
      _ => <Widget>[
        Text(unknownNodeLabel('${block.kind.nodeName}:${block.id}')),
      ],
    };
    return Semantics(
      container: true,
      child: Card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
}

ControlValueAccessor<dynamic, String>? _accessor(Map<String, dynamic> field) =>
    switch (field['widget']) {
      'money' => _NumberAccessor(integer: true),
      'quantity' => _NumberAccessor(integer: false),
      _ => null,
    };

TextInputType? _keyboard(Map<String, dynamic> field) =>
    switch (field['widget']) {
      'money' => const TextInputType.numberWithOptions(signed: true),
      'quantity' => const TextInputType.numberWithOptions(
        decimal: true,
        signed: true,
      ),
      _ => null,
    };

// Money inputs retain integer minor units. Localization/scale belongs to the
// product catalog; this accessor never converts money to floating point.
final class _NumberAccessor extends ControlValueAccessor<dynamic, String> {
  _NumberAccessor({required this.integer});
  final bool integer;
  @override
  String? modelToViewValue(dynamic modelValue) => modelValue?.toString();
  @override
  dynamic viewToModelValue(String? viewValue) {
    final parsed = integer
        ? int.tryParse(viewValue ?? '')
        : num.tryParse(viewValue ?? '');
    return parsed != null && parsed.isFinite ? parsed : null;
  }
}
