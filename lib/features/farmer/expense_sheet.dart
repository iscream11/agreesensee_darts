import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/formatters.dart';
import '../../core/utils/id_gen.dart';
import '../../core/utils/validators.dart';
import '../../core/widgets/form_fields.dart';
import '../../models/enums.dart';
import '../../models/expense.dart';
import '../../providers/app_actions.dart';
import '../../providers/auth_controller.dart';
import '../../repositories/synced_repository.dart';

/// Opens the modal sheet to add expenses to a declaration's P&L ledger.
Future<void> showExpenseSheet(
  BuildContext context,
  WidgetRef ref,
  String declarationId,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _ExpenseSheet(declarationId: declarationId),
  );
}

/// One expense category on the form: whether it is ticked and what was entered
/// for it. The [id] is fixed for the life of the sheet so that saving again
/// after a failure overwrites a row that already went through instead of
/// adding it twice.
class _Line {
  _Line(this.category) : id = IdGen.uuid();

  final ExpenseCategory category;
  final String id;
  final description = TextEditingController();
  final amount = TextEditingController();
  bool checked = false;
  DateTime date = DateTime.now();

  /// The amount typed, or null while it is empty or not a number.
  double? get parsedAmount =>
      double.tryParse(amount.text.replaceAll(',', '').trim());

  bool get isComplete => (parsedAmount ?? 0) > 0;

  void dispose() {
    description.dispose();
    amount.dispose();
  }
}

class _ExpenseSheet extends ConsumerStatefulWidget {
  const _ExpenseSheet({required this.declarationId});
  final String declarationId;

  @override
  ConsumerState<_ExpenseSheet> createState() => _ExpenseSheetState();
}

class _ExpenseSheetState extends ConsumerState<_ExpenseSheet> {
  final _formKey = GlobalKey<FormState>();
  late final List<_Line> _lines = [
    for (final c in ExpenseCategory.values) _Line(c),
  ];
  bool _saving = false;
  String? _error;

  Iterable<_Line> get _checked => _lines.where((l) => l.checked);

  /// Everything ticked, added up. An unticked category counts for nothing,
  /// whatever was typed into it earlier.
  double get _total =>
      _checked.fold(0.0, (sum, l) => sum + (l.parsedAmount ?? 0));

  /// Save is allowed once something is ticked and every ticked category has
  /// an amount above zero.
  bool get _canSave =>
      _checked.isNotEmpty && _checked.every((l) => l.isComplete);

  @override
  void dispose() {
    for (final l in _lines) {
      l.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_canSave || !_formKey.currentState!.validate()) return;
    final profile = ref.read(farmerContextProvider);
    if (profile == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final now = DateTime.now();
    // Each ticked category is its own expense, with its own description,
    // amount and date.
    final expenses = [
      for (final l in _checked)
        Expense(
          id: l.id,
          declarationId: widget.declarationId,
          farmerId: profile.id,
          category: l.category,
          description: l.description.text.trim(),
          amount: l.parsedAmount!,
          incurredOn: l.date,
          createdAt: now,
        ),
    ];
    try {
      await ref.read(appActionsProvider).saveExpenses(expenses);
      if (mounted) Navigator.of(context).pop();
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error =
            'Not every expense was saved: ${writeErrorMessage(e)} '
            'Tap Save to try again; ones already saved will not repeat.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, bottomInset + 16),
      child: Form(
        key: _formKey,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Add expense',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Tick what you spent on. Each one is saved as its own expense.',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final l in _lines)
                      _CategoryLine(
                        line: l,
                        onToggle: (on) => setState(() {
                          l.checked = on;
                          _error = null;
                        }),
                        onChanged: () => setState(() => _error = null),
                        onDate: (d) => setState(() => l.date = d),
                      ),
                  ],
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                key: const ValueKey('expense-error'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const ValueKey('expense-save'),
              onPressed: _saving || !_canSave ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      height: 18,
                      width: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.check),
              label: Text('Save • ${_pesoLabel(_total)}'),
            ),
          ],
        ),
      ),
    );
  }
}

/// A peso amount without centavos when there are none ("₱2,500"), with them
/// when there are ("₱2,500.50").
String _pesoLabel(double amount) {
  final cents = (amount * 100).round();
  return cents % 100 == 0
      ? Fmt.peso(amount).replaceAll('.00', '')
      : Fmt.peso(amount);
}

class _CategoryLine extends StatelessWidget {
  const _CategoryLine({
    required this.line,
    required this.onToggle,
    required this.onChanged,
    required this.onDate,
  });

  final _Line line;
  final ValueChanged<bool> onToggle;
  final VoidCallback onChanged;
  final ValueChanged<DateTime> onDate;

  @override
  Widget build(BuildContext context) {
    final c = line.category;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CheckboxListTile(
          key: ValueKey('expense-check-${c.wire}'),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: line.checked,
          onChanged: (v) => onToggle(v ?? false),
          title: Text(
            c.label,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          secondary: Icon(c.icon, size: 20),
        ),
        if (line.checked)
          Padding(
            padding: const EdgeInsets.only(left: 12, bottom: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppTextField(
                  key: ValueKey('expense-description-${c.wire}'),
                  label: 'Description (optional)',
                  controller: line.description,
                  hint: 'e.g. Complete 14-14-14 (4 bags)',
                ),
                const SizedBox(height: 12),
                AppTextField(
                  key: ValueKey('expense-amount-${c.wire}'),
                  label: 'Amount (₱)',
                  controller: line.amount,
                  prefixIcon: Icons.payments_outlined,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: AppTextField.decimal,
                  validator: (v) =>
                      Validators.positiveNumber(v, field: 'Amount'),
                  onChanged: (_) => onChanged(),
                ),
                const SizedBox(height: 12),
                AppDateField(
                  key: ValueKey('expense-date-${c.wire}'),
                  label: 'Date incurred',
                  value: line.date,
                  lastDate: DateTime.now(),
                  onChanged: onDate,
                ),
              ],
            ),
          ),
      ],
    );
  }
}
