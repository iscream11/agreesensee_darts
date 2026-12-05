import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/provisional_reference.dart';
import '../../core/utils/rsbsa.dart';
import '../../core/widgets/async_value_view.dart';
import '../../core/widgets/common_widgets.dart';
import '../../core/widgets/metric_tile.dart';
import '../../core/widgets/section_card.dart';
import '../../core/widgets/status_chip.dart';
import '../../models/bagsakan.dart';
import '../../models/crop_declaration.dart';
import '../../models/enums.dart';
import '../../models/production_report.dart';
import '../../models/profile.dart';
import '../../providers/data_providers.dart';
import '../farmer/declaration_detail_screen.dart';
import '../shared/farm_logbook.dart';
import '../shared/farmer_verification_actions.dart';
import '../shared/registry_widgets.dart';

/// Placeholder shown for a field that has no value on record. Missing data is
/// displayed as missing — never filled in.
const notRecorded = 'Not recorded';

/// Everything on record for one farmer, as the MAO sees it: account and
/// verification (with who verified and when), farms, crop declarations (with
/// who encoded each), harvest reports, the farmer's totals, any integrity
/// findings that concern them, and their logbook.
class AdminFarmerDetailScreen extends ConsumerWidget {
  const AdminFarmerDetailScreen({super.key, required this.farmerId});

  final String farmerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Every record this page counts from, loaded together: until all of them
    // have arrived the page shows loading (or the error), never a farmer with
    // zero farms or plantings that simply have not loaded yet.
    final snapAsync = ref.watch(recordsSnapshotProvider);
    final snap = snapAsync.valueOrNull;
    if (snap == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Farmer record')),
        body: AsyncValueView(
          value: snapAsync,
          onRetry: () => invalidateRegistry(ref),
          data: (_) => const SizedBox.shrink(),
        ),
      );
    }
    final staffById = snap.staffById;
    final farms = snap.farms.where((f) => f.ownerId == farmerId).toList();
    final declarations = snap.declarations
        .where((d) => d.farmerId == farmerId)
        .toList()
      ..sort((a, b) => b.plantingDate.compareTo(a.plantingDate));
    final reports = snap.reports
        .where((r) => r.farmerId == farmerId)
        .toList()
      ..sort((a, b) => b.harvestedOn.compareTo(a.harvestedOn));
    final bagsakanById = snap.bagsakanById;
    final coops = ref.watch(allCooperativesProvider).valueOrNull ?? const [];
    final coopById = {for (final c in coops) c.id: c};
    final issues = ref
            .watch(registrySummaryProvider)
            .valueOrNull
            ?.issuesForFarmer(farmerId) ??
        const [];

    final Profile? farmer = snap.farmerById[farmerId];

    String who(String? id) {
      if (id == null) {
        return "the farmer's own account (no staff encoder on record)";
      }
      final s = staffById[id];
      return s == null ? 'unknown account $id' : '${s.fullName} (${s.role.label})';
    }

    if (farmer == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Farmer record')),
        body: EmptyState(
          icon: Icons.person_off_outlined,
          title: 'Farmer account not found',
          message: 'No farmer account with id $farmerId exists. It may '
              'have been deleted.',
        ),
      );
    }
    final f = farmer;
    final active = declarations.where((d) => d.status.isActive).toList();
    final reportByDecl = {for (final r in reports) r.declarationId: r};

    return Scaffold(
      appBar: AppBar(title: Text(f.fullName)),
      body: RefreshIndicator(
        onRefresh: () async => invalidateRegistry(ref),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            const DataSourceNote(),
            const SizedBox(height: 12),
            SectionCard(
              title: 'Account',
              icon: Icons.person_outline,
              trailing: StatusChip.account(f.verification, dense: true),
              child: Column(
                children: [
                  InfoRow(label: 'Name', value: f.formalName),
                  InfoRow(
                      label: 'RSBSA number',
                      value: f.rsbsaNumber == null
                          ? notRecorded
                          : Rsbsa.isSyntheticTest(f.rsbsaNumber)
                              ? '${f.rsbsaNumber} (synthetic test number)'
                              : f.rsbsaNumber!),
                  if (f.provisionalReference != null)
                    InfoRow(
                        label: ProvisionalReference.label,
                        value: f.provisionalReference!),
                  InfoRow(
                      label: 'Barangay', value: f.barangay ?? notRecorded),
                  InfoRow(
                      label: 'Contact number',
                      value: f.contactNumber ?? notRecorded),
                  InfoRow(label: 'Login ID', value: f.email ?? notRecorded),
                  InfoRow(
                      label: 'Cooperative',
                      value: f.cooperativeId == null
                          ? notRecorded
                          : coopById[f.cooperativeId]?.name ??
                              'Unknown cooperative ${f.cooperativeId}'),
                  InfoRow(
                      label: 'Usual bagsakan',
                      value: f.defaultBagsakanId == null
                          ? notRecorded
                          : bagsakanById[f.defaultBagsakanId]?.name ??
                              'Unregistered bagsakan ${f.defaultBagsakanId}'),
                  InfoRow(
                      label: 'Registered',
                      value: f.createdAt == null
                          ? notRecorded
                          : Fmt.date(f.createdAt)),
                ],
              ),
            ),
            const SizedBox(height: 12),
            SectionCard(
              title: 'Verification: ${f.verification.label}',
              icon: f.verification.icon,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (f.verification == AccountVerification.verified ||
                      f.verification == AccountVerification.rejected) ...[
                    InfoRow(
                        label: 'Decided by',
                        value: f.verifiedBy == null
                            ? notRecorded
                            : who(f.verifiedBy)),
                    InfoRow(
                        label: 'Decided on',
                        value: f.verifiedAt == null
                            ? notRecorded
                            : Fmt.date(f.verifiedAt)),
                  ] else
                    Text(
                      f.rsbsaNumber == null
                          ? 'No RSBSA number on record, so there is nothing '
                              'to verify against.'
                          : 'RSBSA ${Rsbsa.displayLabel(f.rsbsaNumber!)} has not been checked yet.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  FarmerVerificationActions(farmer: f, allowReopen: true),
                ],
              ),
            ),
            const SizedBox(height: 12),
            MetricGrid(
              columns: 2,
              children: [
                MetricTile(
                  label: 'Farm area',
                  value: Fmt.area(
                      farms.fold<double>(0, (s, x) => s + x.totalAreaHa)),
                  icon: Icons.landscape_outlined,
                  caption: '${farms.length} farm${farms.length == 1 ? '' : 's'}',
                ),
                MetricTile(
                  label: 'Active plantings',
                  value: '${active.length}',
                  icon: Icons.grass,
                  color: AppColors.info,
                  caption: '${Fmt.area(active.fold<double>(0, (s, d) => s + d.areaHa))} • '
                      '${Fmt.weightTons(active.fold<double>(0, (s, d) => s + d.expectedYieldKg) / 1000)} expected',
                ),
                MetricTile(
                  label: 'Harvest reports',
                  value: '${reports.length}',
                  icon: Icons.local_shipping_outlined,
                  color: AppColors.tertiary,
                  caption: '${Fmt.weightTons(reports.fold<double>(0, (s, r) => s + r.actualYieldKg) / 1000)} harvested',
                ),
                MetricTile(
                  label: 'Encoded by staff',
                  value: '${declarations.where((d) => d.recordedBy != null).length}'
                      ' / ${declarations.length}',
                  icon: Icons.support_agent,
                  color: AppColors.secondary,
                  caption: 'declarations',
                ),
              ],
            ),
            if (issues.isNotEmpty) ...[
              const SizedBox(height: 12),
              SectionCard(
                title: 'Problems in this farmer\'s records (${issues.length})',
                icon: Icons.rule,
                child: Column(
                  children: [
                    for (final i in issues)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(issueIcon(i.severity),
                                size: 16, color: issueColor(i.severity)),
                            const SizedBox(width: 8),
                            Expanded(child: Text(i.message)),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            SectionCard(
              title: 'Farms (${farms.length})',
              icon: Icons.landscape_outlined,
              child: farms.isEmpty
                  ? const Text('No farm on record.')
                  : Column(
                      children: [
                        for (final farm in farms)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(farm.label),
                            subtitle: Text(
                                'Soil: ${farm.soilType ?? notRecorded} • '
                                'Location: ${farm.hasGeo ? '${farm.latitude}, ${farm.longitude}' : notRecorded}'),
                          ),
                      ],
                    ),
            ),
            const SizedBox(height: 12),
            SectionCard(
              title: 'Crop declarations (${declarations.length})',
              icon: Icons.grass,
              child: declarations.isEmpty
                  ? const Text('No crop declarations on record.')
                  : Column(
                      children: [
                        for (final d in declarations)
                          _DeclarationTile(
                            d: d,
                            report: reportByDecl[d.id],
                            recordedBy: who(d.recordedBy),
                            bagsakan: d.bagsakanId == null
                                ? null
                                : bagsakanById[d.bagsakanId],
                          ),
                      ],
                    ),
            ),
            const SizedBox(height: 12),
            SectionCard(
              title: 'Harvest reports (${reports.length})',
              icon: Icons.local_shipping_outlined,
              child: reports.isEmpty
                  ? const Text('No harvest reports on record.')
                  : Column(
                      children: [
                        for (final r in reports)
                          _ReportTile(
                            r: r,
                            recordedBy: who(r.recordedBy),
                            bagsakanName: r.bagsakanId == null
                                ? null
                                : bagsakanById[r.bagsakanId]?.name ??
                                    'unregistered bagsakan ${r.bagsakanId}',
                          ),
                      ],
                    ),
            ),
            // Last, because it is the longest.
            const SizedBox(height: 12),
            SectionCard(
              title: 'Farm logbook',
              icon: Icons.menu_book_outlined,
              child: FarmerLogSection(farmerId: farmerId),
            ),
          ],
        ),
      ),
    );
  }
}

class _DeclarationTile extends StatelessWidget {
  const _DeclarationTile({
    required this.d,
    required this.report,
    required this.recordedBy,
    required this.bagsakan,
  });

  final CropDeclaration d;
  final ProductionReport? report;
  final String recordedBy;
  final Bagsakan? bagsakan;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text('${d.cropName} • ${d.variety} • ${Fmt.area(d.areaHa)}',
          style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(
        'Planted ${Fmt.dateShort(d.plantingDate)} • harvest '
        '${Fmt.dateShort(d.expectedHarvestDate)} • expected '
        '${Fmt.weightKg(d.expectedYieldKg)}\n'
        'Brgy. ${d.barangay} • bagsakan: '
        '${d.bagsakanId == null ? notRecorded : bagsakan?.name ?? 'unregistered ${d.bagsakanId}'}\n'
        'Encoded by $recordedBy'
        '${d.status == DeclarationStatus.harvested && report == null ? '\nHarvest report: missing' : ''}',
      ),
      isThreeLine: true,
      trailing: StatusChip.declaration(d.status, dense: true),
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => DeclarationDetailScreen(declarationId: d.id))),
    );
  }
}

class _ReportTile extends StatelessWidget {
  const _ReportTile({
    required this.r,
    required this.recordedBy,
    required this.bagsakanName,
  });

  final ProductionReport r;
  final String recordedBy;
  final String? bagsakanName;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(
          '${Fmt.weightKg(r.actualYieldKg)} at ${Fmt.peso(r.actualPricePerKg)}/kg',
          style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(
        'Harvested ${Fmt.dateShort(r.harvestedOn)} • ${r.soldToChannel.label}'
        '${bagsakanName != null ? ' — $bagsakanName' : ''}'
        '${r.buyerName != null && bagsakanName == null ? ' — ${r.buyerName}' : ''}\n'
        'Recorded by $recordedBy',
      ),
      isThreeLine: true,
    );
  }
}
