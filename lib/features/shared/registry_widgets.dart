import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/record_scope.dart';
import '../../core/logic/registry_audit.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/provisional_reference.dart';
import '../../core/utils/rsbsa.dart';
import '../../core/widgets/async_value_view.dart';
import '../../core/widgets/common_widgets.dart';
import '../../core/widgets/metric_tile.dart';
import '../../core/widgets/section_card.dart';
import '../../models/enums.dart';
import '../../models/profile.dart';
import '../../providers/core_providers.dart';
import '../../providers/data_providers.dart';
import 'bagsakan_supply_widgets.dart' show OpenFarmer;
import 'record_breakdown.dart';

/// How a farmer's account is identified in a list or banner: the RSBSA number,
/// else the provisional reference labelled as what it is, else neither.
String farmerReferenceLine(Profile farmer) {
  final number = farmer.rsbsaNumber;
  if (number != null) return 'RSBSA ${Rsbsa.displayLabel(number)}';
  final reference = farmer.provisionalReference;
  return reference == null
      ? 'No RSBSA number'
      : ProvisionalReference.describe(reference);
}

/// Whether a roster search for [query] finds [farmer] by number or reference.
///
/// RSBSA numbers are compared on digits, so dashes and spaces do not matter,
/// but only when the query is a number: "PROV-000001" must not bring up
/// everyone with 000001 in their RSBSA number. A provisional reference is
/// compared as text.
bool matchesFarmerNumber(Profile farmer, String query) {
  final q = query.trim().toUpperCase();
  if (q.isEmpty) return false;
  if ((farmer.provisionalReference ?? '').contains(q)) return true;
  if (!RegExp(r'^[0-9\-\s]+$').hasMatch(q)) return false;
  final digits = Rsbsa.normalize(q);
  return digits.isNotEmpty &&
      Rsbsa.normalize(farmer.rsbsaNumber).contains(digits);
}

/// Registry KPIs rendered identically in the Technician dashboard and the
/// MAO/Admin overview. Every figure is a count or sum of records returned by
/// [registrySummaryProvider]; captions say exactly what is counted.
///
/// Each tile opens the records its value is counted from, with the same
/// scope [RegistryAudit] counted it with.
class RegistryMetricGrid extends StatelessWidget {
  const RegistryMetricGrid({
    super.key,
    required this.summary,
    this.columns = 2,
    this.onOpenFarmer,
  });

  final RegistrySummary summary;
  final int columns;

  /// Opens a farmer from a drill-down list in the portal's own view.
  final OpenFarmer? onOpenFarmer;

  @override
  Widget build(BuildContext context) {
    final s = summary;
    return MetricGrid(
      columns: columns,
      children: [
        MetricTile(
          key: const ValueKey('registry-tile-farmers'),
          label: 'Registered farmers',
          value: '${s.farmerCount}',
          icon: Icons.groups,
          color: AppColors.primary,
          caption: '${s.verification(AccountVerification.verified)} verified • '
              '${s.verification(AccountVerification.pending)} pending • '
              '${s.verification(AccountVerification.unverified)} unverified'
              '${s.verification(AccountVerification.rejected) > 0 ? ' • ${s.verification(AccountVerification.rejected)} rejected' : ''}',
          onTap: () => openFarmerBreakdown(
            context,
            title: 'Registered farmers',
            scope: const FarmerScope(),
            onOpenFarmer: onOpenFarmer,
          ),
        ),
        MetricTile(
          key: const ValueKey('registry-tile-farms'),
          label: 'Farms on record',
          value: '${s.farmCount}',
          icon: Icons.landscape_outlined,
          color: AppColors.secondary,
          caption: '${Fmt.area(s.farmAreaHa)} total'
              '${s.farmersWithoutFarm > 0 ? ' • ${s.farmersWithoutFarm} farmer${s.farmersWithoutFarm == 1 ? '' : 's'} without a farm' : ''}',
          onTap: () => openFarmBreakdown(
            context,
            title: 'Farms on record',
            scope: const FarmScope(),
            onOpenFarmer: onOpenFarmer,
          ),
        ),
        MetricTile(
          key: const ValueKey('registry-tile-plantings'),
          label: 'Active plantings',
          value: '${s.activeDeclarations}',
          icon: Icons.grass,
          color: AppColors.info,
          caption: '${s.activeFarmerCount} '
              'farmer${s.activeFarmerCount == 1 ? '' : 's'} • '
              '${Fmt.area(s.activeAreaHa)} • '
              '${Fmt.tons(s.activeExpectedYieldKg / 1000)} expected • '
              '${s.declarationsEncodedByStaff} of ${s.declarationCount} '
              'declarations encoded by staff',
          onTap: () => openDeclarationBreakdown(
            context,
            title: 'Active plantings',
            scope: const DeclarationScope.standing(),
            onOpenFarmer: onOpenFarmer,
          ),
        ),
        MetricTile(
          key: const ValueKey('registry-tile-reports'),
          label: 'Harvest reports',
          value: '${s.harvestReportCount}',
          icon: Icons.local_shipping,
          color: AppColors.tertiary,
          caption: '${Fmt.tons(s.harvestedKg / 1000)} harvested • '
              '${s.bagsakanDeliveryCount} sold to a bagsakan '
              '(${Fmt.tons(s.bagsakanDeliveredKg / 1000)})',
          onTap: () => openHarvestReportBreakdown(
            context,
            title: 'Harvest reports',
            scope: const HarvestReportScope(),
            onOpenFarmer: onOpenFarmer,
          ),
        ),
      ],
    );
  }
}

/// Where the figures on screen were read from, so nobody mistakes on-device
/// demo data for the municipal database.
class DataSourceNote extends ConsumerWidget {
  const DataSourceNote({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final demo = ref.watch(isDemoModeProvider);
    final online = ref.watch(connectivityProvider).valueOrNull ?? true;
    // Live and online is the normal case: nothing to say. The old note
    // ("…Supabase. Offline, the last synced copy is shown.") read as an error.
    if (!demo && online) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(demo ? Icons.phone_android : Icons.cloud_off_outlined,
            size: 14, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            demo
                ? 'Demo data on this device — not live municipal records.'
                : 'You are offline. Showing the last copy synced to this '
                    'phone.',
            style: theme.textTheme.labelSmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

Color issueColor(IssueSeverity s) => switch (s) {
      IssueSeverity.error => AppColors.danger,
      IssueSeverity.warning => AppColors.riskModerate,
      IssueSeverity.info => AppColors.info,
    };

IconData issueIcon(IssueSeverity s) => switch (s) {
      IssueSeverity.error => Icons.error_outline,
      IssueSeverity.warning => Icons.warning_amber_rounded,
      IssueSeverity.info => Icons.help_outline,
    };

/// The first few integrity findings, with a link to the full list.
class RegistryIssuesCard extends StatelessWidget {
  const RegistryIssuesCard({super.key, required this.summary, this.limit = 5});

  final RegistrySummary summary;
  final int limit;

  @override
  Widget build(BuildContext context) {
    final issues = summary.issues;
    final theme = Theme.of(context);
    return SectionCard(
      title: issues.isEmpty
          ? 'Record checks: no problems found'
          : 'Records needing attention (${issues.length})',
      subtitle: issues.isEmpty
          ? 'Every farmer, farm, planting and harvest record links up.'
          : '${summary.countIssues(IssueSeverity.error)} errors • '
              '${summary.countIssues(IssueSeverity.warning)} warnings • '
              '${summary.countIssues(IssueSeverity.info)} missing data',
      icon: issues.isEmpty ? Icons.fact_check_outlined : Icons.rule,
      trailing: issues.isEmpty
          ? null
          : TextButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => const RegistryChecksScreen())),
              child: const Text('See all'),
            ),
      child: issues.isEmpty
          ? const SizedBox.shrink()
          : Column(
              children: [
                for (final i in issues.take(limit))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(issueIcon(i.severity),
                            size: 16, color: issueColor(i.severity)),
                        const SizedBox(width: 8),
                        Expanded(
                            child: Text(i.message,
                                style: theme.textTheme.bodySmall)),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

/// Every integrity finding over the registry, filterable by severity.
class RegistryChecksScreen extends ConsumerStatefulWidget {
  const RegistryChecksScreen({super.key, this.embedded = false});

  /// True when shown as a tab (no back button).
  final bool embedded;

  @override
  ConsumerState<RegistryChecksScreen> createState() =>
      _RegistryChecksScreenState();
}

class _RegistryChecksScreenState extends ConsumerState<RegistryChecksScreen> {
  IssueSeverity? _severity;

  @override
  Widget build(BuildContext context) {
    final summaryAsync = ref.watch(registrySummaryProvider);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !widget.embedded,
        title: const Text('Record Checks'),
      ),
      body: RefreshIndicator(
        onRefresh: () async => invalidateRegistry(ref),
        child: AsyncValueView(
          value: summaryAsync,
          onRetry: () => invalidateRegistry(ref),
          data: (s) {
            final shown = _severity == null
                ? s.issues
                : s.issues.where((i) => i.severity == _severity).toList();
            final byKind = <IssueKind, List<RegistryIssue>>{};
            for (final i in shown) {
              byKind.putIfAbsent(i.kind, () => []).add(i);
            }
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                const DataSourceNote(),
                const SizedBox(height: 8),
                Text(
                  'Checks every farmer, farm, planting, harvest and bagsakan '
                  'record for broken links, contradictions and missing '
                  'information. Nothing is corrected automatically — fix the '
                  'record at its source.',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: Text('All (${s.issues.length})'),
                      selected: _severity == null,
                      onSelected: (_) => setState(() => _severity = null),
                    ),
                    for (final sev in IssueSeverity.values)
                      ChoiceChip(
                        avatar: Icon(issueIcon(sev),
                            size: 16, color: issueColor(sev)),
                        label: Text('${sev.label} (${s.countIssues(sev)})'),
                        selected: _severity == sev,
                        onSelected: (_) => setState(
                            () => _severity = _severity == sev ? null : sev),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                if (shown.isEmpty)
                  const EmptyState(
                    icon: Icons.fact_check_outlined,
                    title: 'No problems found',
                    message: 'All records link up for this filter.',
                  )
                else
                  for (final entry in byKind.entries) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 8, bottom: 6),
                      child: Text('${entry.key.label} (${entry.value.length})',
                          style: theme.textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w800)),
                    ),
                    for (final i in entry.value)
                      Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          leading: Icon(issueIcon(i.severity),
                              color: issueColor(i.severity)),
                          title: Text(i.message,
                              style: theme.textTheme.bodyMedium),
                          subtitle: i.recordId == null
                              ? null
                              : Text('Record ${i.recordId}',
                                  style: theme.textTheme.labelSmall),
                        ),
                      ),
                  ],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Re-reads every source behind [registrySummaryProvider].
void invalidateRegistry(WidgetRef ref) {
  ref.invalidate(allFarmersProvider);
  ref.invalidate(allStaffProvider);
  ref.invalidate(allFarmsProvider);
  ref.invalidate(allDeclarationsProvider);
  ref.invalidate(allProductionReportsProvider);
  ref.invalidate(bagsakansProvider);
  ref.invalidate(farmLogProvider);
}
