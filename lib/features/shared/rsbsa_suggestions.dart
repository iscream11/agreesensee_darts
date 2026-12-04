import 'package:flutter/material.dart';

import '../../core/utils/rsbsa.dart';

/// Drop-down under an RSBSA number field: the synthetic test numbers that start
/// with what has been typed. Shows nothing when [numbers] is empty.
///
/// Numbers only, and only test numbers: see `RsbsaRepository.suggestions`.
class RsbsaSuggestions extends StatelessWidget {
  const RsbsaSuggestions({
    super.key,
    required this.numbers,
    required this.onPick,
  });

  final List<String> numbers;
  final ValueChanged<String> onPick;

  static const _rowHeight = 44.0;

  /// Rows visible before the list scrolls. The half row shows there is more.
  static const _visibleRows = 4.5;

  @override
  Widget build(BuildContext context) {
    if (numbers.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final rows = numbers.length < _visibleRows ? numbers.length : _visibleRows;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Material(
        elevation: 3,
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
              child: Text(
                '${Rsbsa.syntheticLabel} (${numbers.length})',
                style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w700),
              ),
            ),
            SizedBox(
              height: rows * _rowHeight,
              child: ListView.builder(
                padding: EdgeInsets.zero,
                primary: false,
                itemExtent: _rowHeight,
                itemCount: numbers.length,
                itemBuilder: (context, i) => InkWell(
                  key: ValueKey('rsbsa-suggestion-${numbers[i]}'),
                  onTap: () => onPick(numbers[i]),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child:
                          Text(numbers[i], style: theme.textTheme.bodyMedium),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
