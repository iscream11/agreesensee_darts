import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/logic/calamity_review.dart';
import '../../core/logic/logbook_evidence.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/async_value_view.dart';
import '../../core/widgets/common_widgets.dart';
import '../../core/widgets/photo_widgets.dart';
import '../../core/widgets/section_card.dart';
import '../../core/widgets/status_chip.dart';
import '../../models/calamity_report.dart';
import '../../models/enums.dart';
import '../../models/profile.dart';
import '../../providers/app_actions.dart';
import '../../providers/auth_controller.dart';
import '../../providers/data_providers.dart';
import '../../repositories/synced_repository.dart';
import 'registry_widgets.dart';

// ── Entry point on the dashboards ────────────────────────────────────────────

/// Dashboard card that shows how many calamity reports are waiting on a
/// decision and opens the review queue. Used on the Technician and MAO
/// overviews.
class CalamityInboxCard extends ConsumerWidget {
  const CalamityInboxCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reports = ref.watch(allCalamitiesProvider);
    final open = ref.watch(openCalamityCountProvider);
    final theme = Theme.of(context);
    final total = reports.valueOrNull?.length ?? 0;
    return SectionCard(
      title: 'Calamity reports',
      subtitle: reports.isLoading && total == 0
          ? 'Loading…'
          : '$total on record',
      icon: Icons.report_problem_outlined,
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const CalamityReviewScreen()),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: (open > 0 ? AppColors.danger : AppColors.success)
                  .withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              '$open',
              key: const ValueKey('calamity-open-count'),
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w900,
                color: open > 0 ? AppColors.danger : AppColors.success,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              open == 0
                  ? 'Nothing is waiting for review.'
                  : open == 1
                  ? '1 report is waiting for a decision — verify the '
                        'damage so the farmer can be endorsed for subsidy.'
                  : '$open reports are waiting for a decision — verify the '
                        'damage so farmers can be endorsed for subsidy.',
              style: theme.textTheme.bodyMedium,
            ),
          ),
          const Icon(Icons.chevron_right),
        ],
      ),
    );
  }
}

// ── Review queue ─────────────────────────────────────────────────────────────

/// Every calamity report in the municipality, filterable by status and
/// barangay, for the technician, BAW and MAO to verify.
class CalamityReviewScreen extends ConsumerStatefulWidget {
  const CalamityReviewScreen({super.key});

  @override
  ConsumerState<CalamityReviewScreen> createState() =>
      _CalamityReviewScreenState();
}

class _CalamityReviewScreenState extends ConsumerState<CalamityReviewScreen> {
  /// null = every status; otherwise one status. "Open" is its own chip.
  VerificationStatus? _status;
  bool _openOnly = true;
  String? _barangay;

  @override
  Widget build(BuildContext context) {
    final reportsAsync = ref.watch(allCalamitiesProvider);
    final farmers = ref.watch(allFarmersProvider).valueOrNull ?? const [];
    final farmerById = {for (final f in farmers) f.id: f};

    return Scaffold(
      appBar: AppBar(title: const Text('Calamity reports')),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(allCalamitiesProvider),
        child: AsyncValueView(
          value: reportsAsync,
          onRetry: () => ref.invalidate(allCalamitiesProvider),
          data: (all) {
            final shown = all.where((r) {
              if (_barangay != null && r.barangay != _barangay) return false;
              if (_openOnly) return CalamityReview.isOpen(r);
              return _status == null || r.status == _status;
            }).toList();
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                _Filters(
                  all: all,
                  openOnly: _openOnly,
                  status: _status,
                  barangay: _barangay,
                  onOpenOnly: () => setState(() {
                    _openOnly = true;
                    _status = null;
                  }),
                  onStatus: (s) => setState(() {
                    _openOnly = false;
                    _status = s;
                  }),
                  onBarangay: (b) => setState(() => _barangay = b),
                ),
                const SizedBox(height: 12),
                if (shown.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 48),
                    child: EmptyState(
                      icon: Icons.fact_check_outlined,
                      title: 'No reports here',
                      message:
                          'Nothing matches this filter. Pull down to refresh.',
                    ),
                  )
                else
                  for (final r in shown)
                    _ReportTile(
                      report: r,
                      farmer: farmerById[r.farmerId],
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => CalamityDetailScreen(reportId: r.id),
                        ),
                      ),
                    ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Filters extends StatelessWidget {
  const _Filters({
    required this.all,
    required this.openOnly,
    required this.status,
    required this.barangay,
    required this.onOpenOnly,
    required this.onStatus,
    required this.onBarangay,
  });

  final List<CalamityReport> all;
  final bool openOnly;
  final VerificationStatus? status;
  final String? barangay;
  final VoidCallback onOpenOnly;
  final ValueChanged<VerificationStatus?> onStatus;
  final ValueChanged<String?> onBarangay;

  @override
  Widget build(BuildContext context) {
    final openCount = all.where(CalamityReview.isOpen).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              ChoiceChip(
                key: const ValueKey('calamity-filter-open'),
                label: Text('Needs review ($openCount)'),
                selected: openOnly,
                onSelected: (_) => onOpenOnly(),
              ),
              const SizedBox(width: 8),
              ChoiceChip(
                key: const ValueKey('calamity-filter-all'),
                label: Text('All (${all.length})'),
                selected: !openOnly && status == null,
                onSelected: (_) => onStatus(null),
              ),
              for (final s in VerificationStatus.values) ...[
                const SizedBox(width: 8),
                ChoiceChip(
                  label: Text(
                    '${s.label} (${all.where((r) => r.status == s).length})',
                  ),
                  selected: !openOnly && status == s,
                  onSelected: (_) => onStatus(s),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String?>(
          initialValue: barangay,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Barangay',
            prefixIcon: Icon(Icons.location_on_outlined),
            isDense: true,
          ),
          items: [
            const DropdownMenuItem<String?>(
              value: null,
              child: Text('All barangays'),
            ),
            for (final b in AppConstants.barangays)
              DropdownMenuItem<String?>(value: b, child: Text(b)),
          ],
          onChanged: onBarangay,
        ),
      ],
    );
  }
}

class _ReportTile extends StatelessWidget {
  const _ReportTile({
    required this.report,
    required this.farmer,
    required this.onTap,
  });

  final CalamityReport report;
  final Profile? farmer;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final loss = report.lossPercent;
    final lossColor = loss >= 50
        ? AppColors.danger
        : loss >= 25
        ? AppColors.warning
        : AppColors.riskModerate;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              CircleAvatar(
                backgroundColor: AppColors.danger.withValues(alpha: 0.12),
                child: Icon(report.type.icon, color: AppColors.danger),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      farmer?.fullName ?? 'Unknown farmer',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    Text(
                      '${report.type.label} • ${report.barangay} • '
                      '${Fmt.dateShort(report.occurredOn)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 12,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '${loss.toStringAsFixed(0)}% loss',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            color: lossColor,
                          ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              report.photoUrls.isEmpty
                                  ? Icons.no_photography_outlined
                                  : Icons.photo_outlined,
                              size: 16,
                              color: report.photoUrls.isEmpty
                                  ? AppColors.warning
                                  : theme.colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                report.photoUrls.isEmpty
                                    ? 'No photos'
                                    : '${report.photoUrls.length}',
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              StatusChip.verification(report.status, dense: true),
            ],
          ),
        ),
      ),
    );
  }
}

// ── One report ───────────────────────────────────────────────────────────────

/// A single report with its photos and the decisions the signed-in role may
/// take. Reads the report from [allCalamitiesProvider] so it refreshes the
/// moment a decision is saved.
class CalamityDetailScreen extends ConsumerWidget {
  const CalamityDetailScreen({super.key, required this.reportId});

  final String reportId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reports = ref.watch(allCalamitiesProvider).valueOrNull ?? const [];
    final report = reports.where((r) => r.id == reportId).firstOrNull;
    final farmers = ref.watch(allFarmersProvider).valueOrNull ?? const [];
    final staff = ref.watch(allStaffProvider).valueOrNull ?? const [];
    final declarations =
        ref.watch(allDeclarationsProvider).valueOrNull ?? const [];
    final me = ref.watch(currentProfileProvider);

    if (report == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Calamity report')),
        body: const EmptyState(
          icon: Icons.search_off,
          title: 'Report not found',
          message: 'It may have been removed. Go back and refresh.',
        ),
      );
    }

    final farmer = farmers.where((f) => f.id == report.farmerId).firstOrNull;
    final declaration = declarations
        .where((d) => d.id == report.declarationId)
        .firstOrNull;
    final reviewer = staff.where((s) => s.id == report.verifiedBy).firstOrNull;
    final actions = me == null
        ? const <VerificationStatus>[]
        : CalamityReview.allowedNext(me.role, report.status);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: Text(report.type.label)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Row(
            children: [
              StatusChip.verification(report.status),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  me != null && CalamityReview.canReview(me.role)
                      ? CalamityReview.explainForStaff(report.status)
                      : CalamityReview.explain(report.status),
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SectionCard(
            title: 'Farmer',
            icon: Icons.person_outline,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  farmer?.fullName ?? 'Unknown farmer',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                  ),
                ),
                if (farmer != null) ...[
                  Text(
                    farmerReferenceLine(farmer),
                    style: theme.textTheme.bodySmall,
                  ),
                  if (farmer.contactNumber != null)
                    Text(
                      'Contact: ${farmer.contactNumber}',
                      style: theme.textTheme.bodySmall,
                    ),
                ],
                Text(
                  'Brgy. ${report.barangay}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SectionCard(
            title: 'Damage reported',
            icon: Icons.warning_amber_rounded,
            child: Column(
              children: [
                _Fact('Date occurred', Fmt.date(report.occurredOn)),
                _Fact('Crop loss', '${report.lossPercent.toStringAsFixed(0)}%'),
                _Fact('Affected area', Fmt.area(report.affectedAreaHa)),
                if (report.estimatedLossValue != null)
                  _Fact('Estimated loss', Fmt.peso(report.estimatedLossValue!)),
                if (declaration != null)
                  _Fact(
                    'Affected crop',
                    '${declaration.cropName} • ${declaration.variety} '
                        '(${Fmt.area(declaration.areaHa)})',
                  ),
                if (report.createdAt != null)
                  _Fact('Reported', Fmt.dateTime(report.createdAt)),
                if (report.description != null) ...[
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(report.description!),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          SectionCard(
            title: 'Photos',
            subtitle: report.photoUrls.isEmpty
                ? 'The farmer attached no photos'
                : '${report.photoUrls.length} attached — tap to enlarge',
            icon: Icons.photo_library_outlined,
            child: report.photoUrls.isEmpty
                ? Text(
                    'Without photos, confirm the damage on a field visit '
                    'before verifying.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.warning,
                    ),
                  )
                : PhotoStrip(photos: report.photoUrls, size: 110),
          ),
          const SizedBox(height: 12),
          _ActivityEvidence(report: report),
          if (report.verifiedAt != null || report.verifierNote != null) ...[
            const SizedBox(height: 12),
            SectionCard(
              title: 'Review',
              icon: Icons.fact_check_outlined,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (report.verifiedAt != null)
                    Text(
                      '${report.status.label} by '
                      '${reviewer?.fullName ?? 'staff'} on '
                      '${Fmt.dateTime(report.verifiedAt)}',
                      style: theme.textTheme.bodySmall,
                    ),
                  if (report.verifierNote != null) ...[
                    const SizedBox(height: 6),
                    Text(report.verifierNote!),
                  ],
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
          if (actions.isEmpty)
            Text(
              me != null && CalamityReview.canReview(me.role)
                  ? 'No further action is available to your role. The MAO can '
                        'reopen a decided report.'
                  : 'You can view this report but not review it.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            )
          else
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final next in actions)
                  _ActionButton(
                    next: next,
                    onPressed: () =>
                        _decide(context, ref, report, next, farmer),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Future<void> _decide(
    BuildContext context,
    WidgetRef ref,
    CalamityReport report,
    VerificationStatus next,
    Profile? farmer,
  ) async {
    final note = await showDialog<String>(
      context: context,
      builder: (_) => _DecisionDialog(next: next, farmerName: farmer?.fullName),
    );
    if (note == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(appActionsProvider)
          .reviewCalamity(report, next, note: note);
      messenger.showSnackBar(
        SnackBar(content: Text('Report marked ${next.label}.')),
      );
    } on Object catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Not saved: ${e is ArgumentError ? e.message : writeErrorMessage(e)}',
          ),
        ),
      );
    }
  }
}

/// The farmer's logbook for the weeks before the event, so the reviewer can
/// check the claim against a dated record (Objective 4). Read-only, costs
/// hidden, and informational: it never blocks a decision.
class _ActivityEvidence extends ConsumerWidget {
  const _ActivityEvidence({required this.report});

  final CalamityReport report;

  /// How many entries to list before the rest are summarised.
  static const int _shown = 8;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final log = ref.watch(farmLogProvider(report.farmerId));

    return SectionCard(
      key: const Key('calamity-activity-evidence'),
      title: 'Farm activity before the event',
      subtitle: report.declarationId == null
          ? 'From the farmer\'s logbook, all crops'
          : 'From the farmer\'s logbook, affected crop only',
      icon: Icons.menu_book_outlined,
      child: AsyncValueView<List<FarmLogRow>>(
        value: log,
        onRetry: () => ref.invalidate(farmLogProvider(report.farmerId)),
        data: (rows) {
          final evidence = LogbookEvidence.from(
            entries: [for (final r in rows) r.entry],
            eventDate: report.occurredOn,
            declarationId: report.declarationId,
          );
          final shown = evidence.inWindow.take(_shown).toList();
          final hidden = evidence.inWindow.length - shown.length;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                evidence.headline,
                key: const Key('calamity-activity-headline'),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              if (evidence.inWindow.isEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  'Some farmers log late or not at all. Confirm on a field '
                  'visit if the photos are not enough.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
              for (final e in shown)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(e.activity.icon,
                          size: 20, color: theme.colorScheme.primary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${Fmt.date(e.performedOn)} • '
                              '${e.activity.label}',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w600),
                            ),
                            if (e.inputUsed != null)
                              Text(
                                e.quantity == null
                                    ? e.inputUsed!
                                    : '${e.inputUsed} — '
                                        '${Fmt.number(e.quantity!)}'
                                        '${e.unit == null ? '' : ' ${e.unit}'}',
                                style: theme.textTheme.bodySmall,
                              ),
                            if (e.plannedActivityId != null)
                              Text(
                                'Ticked on the crop calendar',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              if (hidden > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '+ $hidden earlier ${hidden == 1 ? 'entry' : 'entries'} '
                    'in the window',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              if (evidence.loggedAfter > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '${evidence.loggedAfter} '
                    '${evidence.loggedAfter == 1 ? 'entry' : 'entries'} '
                    'logged after the event.',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 120,
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    ),
  );
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({required this.next, required this.onPressed});
  final VerificationStatus next;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final (icon, label, color) = switch (next) {
      VerificationStatus.submitted => (Icons.undo, 'Reopen', AppColors.pending),
      VerificationStatus.underReview => (
        Icons.manage_search,
        'Start review',
        AppColors.info,
      ),
      VerificationStatus.verified => (
        Icons.verified_outlined,
        'Verify damage',
        AppColors.success,
      ),
      VerificationStatus.endorsed => (
        Icons.workspace_premium_outlined,
        'Endorse for subsidy',
        AppColors.success,
      ),
      VerificationStatus.declined => (Icons.block, 'Decline', AppColors.danger),
    };
    final key = ValueKey('calamity-action-${next.wire}');
    return next == VerificationStatus.declined
        ? OutlinedButton.icon(
            key: key,
            onPressed: onPressed,
            icon: Icon(icon),
            label: Text(label),
            style: OutlinedButton.styleFrom(foregroundColor: color),
          )
        : FilledButton.icon(
            key: key,
            onPressed: onPressed,
            icon: Icon(icon),
            label: Text(label),
            style: FilledButton.styleFrom(backgroundColor: color),
          );
  }
}

class _DecisionDialog extends StatefulWidget {
  const _DecisionDialog({required this.next, this.farmerName});
  final VerificationStatus next;
  final String? farmerName;

  @override
  State<_DecisionDialog> createState() => _DecisionDialogState();
}

class _DecisionDialogState extends State<_DecisionDialog> {
  final _note = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mustExplain = CalamityReview.requiresNote(widget.next);
    return AlertDialog(
      title: Text('Mark as ${widget.next.label}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${widget.farmerName ?? 'The farmer'} will see this status and '
            'your note.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('calamity-decision-note'),
            controller: _note,
            maxLines: 3,
            decoration: InputDecoration(
              labelText: mustExplain ? 'Reason (required)' : 'Note (optional)',
              errorText: _error,
              border: const OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('calamity-decision-confirm'),
          onPressed: () {
            if (mustExplain && _note.text.trim().isEmpty) {
              setState(() => _error = 'Say why — the farmer will read this.');
              return;
            }
            Navigator.of(context).pop(_note.text.trim());
          },
          child: const Text('Confirm'),
        ),
      ],
    );
  }
}

// ── What the farmer sees ─────────────────────────────────────────────────────

/// The outcome of a report for the farmer who filed it: what the status means
/// and, once someone has reviewed it, their note.
class ReviewOutcome extends StatelessWidget {
  const ReviewOutcome({super.key, required this.report});

  final CalamityReport report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final declined = report.status == VerificationStatus.declined;
    final good =
        report.status == VerificationStatus.verified ||
        report.status == VerificationStatus.endorsed;
    final color = declined
        ? AppColors.danger
        : good
        ? AppColors.success
        : theme.colorScheme.onSurfaceVariant;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            CalamityReview.explain(report.status),
            style: theme.textTheme.bodySmall?.copyWith(color: color),
          ),
          if (report.verifierNote != null) ...[
            const SizedBox(height: 4),
            Text(
              'Note: ${report.verifierNote}',
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          if (report.verifiedAt != null)
            Text(
              Fmt.date(report.verifiedAt),
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}
