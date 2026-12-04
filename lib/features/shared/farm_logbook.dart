import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/async_value_view.dart';
import '../../core/widgets/common_widgets.dart';
import '../../providers/auth_controller.dart';
import '../../providers/data_providers.dart';
import '../../repositories/entity_repositories.dart';
import 'registry_widgets.dart';

const _notRecorded = 'Not recorded';

String _farmerName(FarmLogRow row) =>
    row.farmer?.fullName ?? 'Unknown farmer account (${row.entry.farmerId})';

String _cropName(FarmLogRow row) {
  final d = row.declaration;
  if (d != null) return '${d.cropName} • ${d.variety}';
  return row.entry.declarationId == null
      ? _notRecorded
      : 'Unknown declaration (${row.entry.declarationId})';
}

/// The farmers' logbooks as the MAO and cooperatives see them: the latest of the
/// same entries the farmers see, read-only. Costs are the farmer's own ledger and
/// are not shown here.
class FarmLogbookScreen extends ConsumerStatefulWidget {
  const FarmLogbookScreen({super.key, this.membersOnly = false});

  /// Only farmers of the signed-in account's cooperative.
  final bool membersOnly;

  @override
  ConsumerState<FarmLogbookScreen> createState() => _FarmLogbookScreenState();
}

class _FarmLogbookScreenState extends ConsumerState<FarmLogbookScreen> {
  String _query = '';

  bool _matches(FarmLogRow row) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return [
      _farmerName(row),
      _cropName(row),
      row.entry.title,
      row.entry.activity.label,
    ].any((s) => s.toLowerCase().contains(q));
  }

  @override
  Widget build(BuildContext context) {
    final coopId = ref.watch(currentProfileProvider)?.cooperativeId;

    return Scaffold(
      appBar: AppBar(
        title: Text(
            widget.membersOnly ? 'Members\' Farm Logbook' : 'Farm Logbook'),
        // Pulling down does not work with a mouse.
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: () => invalidateRegistry(ref),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async => invalidateRegistry(ref),
        child: AsyncValueView(
          value: ref.watch(farmLogProvider(null)),
          onRetry: () => invalidateRegistry(ref),
          data: (all) {
            final visible = widget.membersOnly
                ? all
                    .where((r) =>
                        coopId != null && r.farmer?.cooperativeId == coopId)
                    .toList()
                : all;
            final rows = visible.where(_matches).toList();
            return ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              itemCount: rows.isEmpty ? 2 : rows.length + 1,
              itemBuilder: (context, i) {
                if (i == 0) {
                  return _header(rows.length,
                      cut: all.length >= LogbookRepository.recentLimit);
                }
                if (rows.isEmpty) {
                  return EmptyState(
                    icon: Icons.menu_book,
                    title: visible.isEmpty
                        ? 'No logbook entries'
                        : 'No entries match',
                    message: visible.isEmpty
                        ? 'Activities appear here when farmers tick them on '
                            'their calendar or log them.'
                        : 'Try another farmer, crop, or activity.',
                  );
                }
                final row = rows[i - 1];
                return Card(
                  key: ValueKey('farm-log-${row.entry.id}'),
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: FarmLogTile(row: row),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  /// [cut] when there may be older entries than the ones loaded.
  Widget _header(int count, {required bool cut}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const DataSourceNote(),
            const SizedBox(height: 10),
            TextField(
              decoration: const InputDecoration(
                hintText: 'Search farmer, crop, or activity',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
            const SizedBox(height: 10),
            Text('$count ${count == 1 ? 'entry' : 'entries'}, latest first',
                style: Theme.of(context).textTheme.bodySmall),
            if (cut)
              Text(
                'Only the latest ${Fmt.number(LogbookRepository.recentLimit)} '
                'entries of all farmers are listed here.'
                '${widget.membersOnly ? '' : ' Open a farmer under Farmers to see their whole logbook.'}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        ),
      );
}

/// One logbook entry, read-only.
class FarmLogTile extends StatelessWidget {
  const FarmLogTile({super.key, required this.row, this.showFarmer = true});

  final FarmLogRow row;
  final bool showFarmer;

  @override
  Widget build(BuildContext context) {
    final e = row.entry;
    final quantity = e.quantity == null
        ? ''
        : ' — ${Fmt.number(e.quantity!)} ${e.unit ?? ''}'.trimRight();
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        backgroundColor: AppColors.secondary.withValues(alpha: 0.12),
        child: Icon(e.activity.icon, color: AppColors.secondary),
      ),
      title: Text(e.title, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text([
        if (showFarmer) 'Farmer: ${_farmerName(row)}',
        'Crop: ${_cropName(row)}',
        'Done: ${Fmt.date(e.performedOn)} • ${e.activity.label}',
        'Input used: ${e.inputUsed == null ? _notRecorded : '${e.inputUsed}$quantity'}',
        if (e.details != null) e.details!,
        if (e.plannedActivityId != null) 'From the crop calendar',
      ].join('\n')),
    );
  }
}

/// One farmer's logbook, for the MAO's farmer record.
class FarmerLogSection extends ConsumerWidget {
  const FarmerLogSection({super.key, required this.farmerId});

  final String farmerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) => AsyncValueView(
        value: ref.watch(farmLogProvider(farmerId)),
        onRetry: () => ref.invalidate(farmLogProvider(farmerId)),
        data: (rows) {
          if (rows.isEmpty) return const Text('No logbook entries on record.');
          return Column(
            children: [
              for (final r in rows) FarmLogTile(row: r, showFarmer: false),
            ],
          );
        },
      );
}
