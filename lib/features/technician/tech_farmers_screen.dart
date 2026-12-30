import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/async_value_view.dart';
import '../../core/widgets/common_widgets.dart';
import '../../core/widgets/status_chip.dart';
import '../../models/bagsakan.dart';
import '../../models/crop_declaration.dart';
import '../../models/enums.dart';
import '../../models/farm.dart';
import '../../models/production_report.dart';
import '../../models/profile.dart';
import '../../providers/data_providers.dart';
import '../farmer/declaration_detail_screen.dart';
import '../farmer/declaration_form_screen.dart';
import '../farmer/production_report_sheet.dart';
import '../shared/farmer_verification_actions.dart';
import '../shared/registry_widgets.dart';
import 'tech_farmer_workspace_screen.dart';
import 'tech_harvest_interview_sheet.dart';
import 'tech_register_farmer_sheet.dart';

export 'tech_harvest_interview_sheet.dart' show showRecordPastHarvestSheet;
export 'tech_register_farmer_sheet.dart' show showRegisterFarmerInterviewSheet;

/// Technician / MAO farmer directory and field-recording screen.
///
/// Supports:
/// 1. Registering a farmer account + farm + last harvest drop-off ("last nga
///    anihan, diin tana nag bagsak") directly from a field interview.
/// 2. Recording what a farmer planted ("gn tanom") with live bagsakan supply vs.
///    demand warnings.
/// 3. Recording what a farmer harvested and delivered ("gn bagsak") to a
///    bagsakan (both current standing crops and past harvests from interviews).
class TechFarmersScreen extends ConsumerStatefulWidget {
  const TechFarmersScreen({super.key});

  @override
  ConsumerState<TechFarmersScreen> createState() => _TechFarmersScreenState();
}

class _TechFarmersScreenState extends ConsumerState<TechFarmersScreen> {
  String _search = '';
  String? _barangayFilter;
  AccountVerification? _verificationFilter;

  @override
  Widget build(BuildContext context) {
    // Accounts and the records counted per farmer arrive together, so no
    // farmer is shown with zero plantings or farms while those still load.
    final snapshotAsync = ref.watch(recordsSnapshotProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Farmers & Field Recording'),
        actions: [
          IconButton(
            tooltip: 'Register Farmer (Interview)',
            icon: const Icon(Icons.person_add_alt_1),
            onPressed: () => showRegisterFarmerInterviewSheet(context, ref),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'tech-register-farmer-fab',
        onPressed: () => showRegisterFarmerInterviewSheet(context, ref),
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('Register Farmer'),
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(allFarmersProvider);
          ref.invalidate(allStaffProvider);
          ref.invalidate(allFarmsProvider);
          ref.invalidate(allDeclarationsProvider);
          ref.invalidate(allProductionReportsProvider);
          ref.invalidate(bagsakansProvider);
        },
        child: AsyncValueView(
          value: snapshotAsync,
          onRetry: () => invalidateRegistry(ref),
          data: (snap) {
            final farmers = snap.farmers;
            final declarations = snap.declarations;
            final reports = snap.reports;
            final bagsakanById = snap.bagsakanById;
            final allFarms = snap.farms;
            final staffById = snap.staffById;
            final filtered = farmers.where((f) {
              if (_barangayFilter != null && f.barangay != _barangayFilter) {
                return false;
              }
              if (_verificationFilter != null &&
                  f.verification != _verificationFilter) {
                return false;
              }
              if (_search.trim().isEmpty) return true;
              final q = _search.toLowerCase().trim();
              return f.fullName.toLowerCase().contains(q) ||
                  matchesFarmerNumber(f, q) ||
                  (f.barangay ?? '').toLowerCase().contains(q);
            }).toList();

            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
              children: [
                TextField(
                  decoration: InputDecoration(
                    hintText: 'Search name, RSBSA or PROV number, barangay...',
                    prefixIcon: const Icon(Icons.search),
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onChanged: (v) => setState(() => _search = v),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 36,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text('All (${farmers.length})'),
                          selected: _barangayFilter == null,
                          onSelected: (_) =>
                              setState(() => _barangayFilter = null),
                        ),
                      ),
                      for (final b in AppConstants.barangays)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(b),
                            selected: _barangayFilter == b,
                            onSelected: (_) => setState(() =>
                                _barangayFilter = _barangayFilter == b ? null : b),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                // One scrollable row: wrapped, four chips took a quarter
                // of a phone screen before the first farmer.
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    spacing: 8,
                    children: [
                    for (final v in AccountVerification.values)
                      FilterChip(
                        avatar: Icon(v.icon, size: 16),
                        label: Text('${v.label} '
                            '(${farmers.where((f) => f.verification == v).length})'),
                        selected: _verificationFilter == v,
                        onSelected: (_) => setState(() => _verificationFilter =
                            _verificationFilter == v ? null : v),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                if (filtered.isEmpty)
                  EmptyState(
                    icon: Icons.people_outline,
                    title: 'No matching farmers',
                    message:
                        'Register a farmer from your field interview to start '
                        'recording their planted crops and bagsakan deliveries.',
                    actionLabel: 'Register Farmer',
                    onAction: () =>
                        showRegisterFarmerInterviewSheet(context, ref),
                  )
                else
                  for (final farmer in filtered)
                    _FarmerRosterCard(
                      farmer: farmer,
                      farms: allFarms
                          .where((f) => f.ownerId == farmer.id)
                          .toList(),
                      staffById: staffById,
                      declarations: declarations
                          .where((d) => d.farmerId == farmer.id)
                          .toList(),
                      reports: reports
                          .where((r) => r.farmerId == farmer.id)
                          .toList(),
                      bagsakanById: bagsakanById,
                    ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _FarmerRosterCard extends ConsumerWidget {
  const _FarmerRosterCard({
    required this.farmer,
    required this.farms,
    required this.declarations,
    required this.reports,
    required this.bagsakanById,
    required this.staffById,
  });

  final Profile farmer;
  final List<Farm> farms;
  final List<CropDeclaration> declarations;
  final List<ProductionReport> reports;
  final Map<String, Bagsakan> bagsakanById;
  final Map<String, Profile> staffById;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final activeDecls = declarations.where((d) => d.status.isActive).toList();
    final expectedBagsakanId =
        ref.watch(expectedBagsakanForFarmerProvider(farmer.id)).valueOrNull;
    final expectedBagsakan =
        expectedBagsakanId != null ? bagsakanById[expectedBagsakanId] : null;
    final farms = this.farms;
    final verifier = farmer.verifiedBy == null
        ? null
        : staffById[farmer.verifiedBy];

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: AppColors.primary.withValues(alpha: 0.14),
                  child: Text(
                    farmer.initials,
                    style: const TextStyle(
                        color: AppColors.primary, fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Beside the name where there is room, under it on a
                      // narrow phone.
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            farmer.fullName,
                            style: const TextStyle(
                                fontWeight: FontWeight.w800, fontSize: 15),
                          ),
                          StatusChip.account(farmer.verification, dense: true),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Brgy. ${farmer.barangay ?? 'not recorded'} • '
                        '${farmerReferenceLine(farmer)}',
                        style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (farmer.isVerified || farmer.verification ==
                AccountVerification.rejected)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '${farmer.verification.label} by '
                  '${farmer.verifiedBy == null ? 'unrecorded account' : verifier?.fullName ?? 'unknown account ${farmer.verifiedBy}'}'
                  '${farmer.verifiedAt != null ? ' on ${Fmt.dateShort(farmer.verifiedAt)}' : ', date not recorded'}',
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
            if (farmer.verification == AccountVerification.pending)
              FarmerVerificationActions(farmer: farmer),
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(Icons.landscape_outlined,
                    size: 15,
                    color: farms.isEmpty
                        ? AppColors.riskModerate
                        : AppColors.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    farms.isEmpty
                        ? 'No farm on record'
                        : farms.map((f) => f.label).join(' • '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                        color: farms.isEmpty ? AppColors.riskModerate : null),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                const Icon(Icons.storefront_outlined,
                    size: 15, color: AppColors.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    expectedBagsakan != null
                        ? 'Expected drop-off: ${expectedBagsakan.name}'
                        : 'Expected drop-off: Not recorded yet',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${activeDecls.length} growing '
              '(${Fmt.area(activeDecls.fold<double>(0, (s, d) => s + d.areaHa))}) • '
              '${reports.length} harvest report${reports.length == 1 ? '' : 's'}',
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            if (activeDecls.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final d in activeDecls)
                    ActionChip(
                      avatar: const Icon(Icons.eco,
                          size: 14, color: AppColors.primary),
                      label: Text(
                        '${d.cropName} (${Fmt.area(d.areaHa)}) • Record Harvest',
                        style: const TextStyle(fontSize: 11),
                      ),
                      onPressed: () =>
                          showProductionReportSheet(context, ref, d),
                    ),
                ],
              ),
            ],
            const Divider(height: 18),
            // Two rows of two at most, each at least 44 dp tall — four
            // wrapped buttons used to stack into a card taller than the screen.
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      textStyle: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                    onPressed: () => openFarmerWorkspace(context, farmer),
                    icon: const Icon(Icons.open_in_new, size: 16),
                    label: const Text('Manage as farmer',
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed: () => _showFarmerHistoryModal(
                    context,
                    farmer: farmer,
                    declarations: declarations,
                    reports: reports,
                    bagsakanById: bagsakanById,
                  ),
                  icon: const Icon(Icons.history, size: 16),
                  label: const Text('Records'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      textStyle: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) =>
                            DeclarationFormScreen(targetFarmer: farmer),
                      ),
                    ),
                    icon: const Icon(Icons.grass, size: 16),
                    label: const Text('Add planting',
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      textStyle: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                    onPressed: () => showRecordPastHarvestSheet(context, ref,
                        farmer: farmer),
                    icon: const Icon(Icons.local_shipping_outlined, size: 16),
                    label: const Text('Add harvest',
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

void _showFarmerHistoryModal(
  BuildContext context, {
  required Profile farmer,
  required List<CropDeclaration> declarations,
  required List<ProductionReport> reports,
  required Map<String, Bagsakan> bagsakanById,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) {
      final reportByDeclId = {for (final r in reports) r.declarationId: r};
      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.65,
        maxChildSize: 0.9,
        builder: (_, controller) => ListView(
          controller: controller,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          children: [
            Text(
              '${farmer.fullName} — Plantings & Bagsakan History',
              style: Theme.of(ctx)
                  .textTheme
                  .titleLarge
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Text(
              'Brgy. ${farmer.barangay ?? '—'} •Tap any record to view full details or compute P&L.',
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            if (declarations.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text('No planting or harvest records yet.'),
              )
            else
              for (final d in declarations)
                Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: d.status.isActive
                          ? AppColors.primary.withValues(alpha: 0.12)
                          : AppColors.secondary.withValues(alpha: 0.12),
                      child: Icon(
                        d.status.icon,
                        color: d.status.isActive
                            ? AppColors.primary
                            : AppColors.secondary,
                      ),
                    ),
                    title: Text('${d.cropName} (${d.variety}) • ${Fmt.area(d.areaHa)}',
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Builder(builder: (_) {
                      final rep = reportByDeclId[d.id];
                      final bName = (rep?.bagsakanId != null
                              ? bagsakanById[rep!.bagsakanId!]?.name
                              : null) ??
                          (d.bagsakanId != null
                              ? bagsakanById[d.bagsakanId!]?.name
                              : null) ??
                          rep?.buyerName;
                      if (rep != null) {
                        return Text(
                          'Harvested ${Fmt.weightKg(rep.actualYieldKg)} on ${Fmt.dateShort(rep.harvestedOn)}'
                          '${bName != null ? ' • Gn bagsak: $bName' : ''}',
                        );
                      }
                      return Text(
                        'Expected harvest ${Fmt.dateShort(d.expectedHarvestDate)} (${Fmt.weightKg(d.expectedYieldKg)})'
                        '${bName != null ? ' • Expected bagsakan: $bName' : ''}',
                      );
                    }),
                    trailing: StatusChip.declaration(d.status, dense: true),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) =>
                              DeclarationDetailScreen(declarationId: d.id),
                        ),
                      );
                    },
                  ),
                ),
          ],
        ),
      );
    },
  );
}

