import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/app_config.dart';
import '../../core/constants/app_constants.dart';
import '../../core/logic/record_scope.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/async_value_view.dart';
import '../../core/widgets/common_widgets.dart';
import '../../core/widgets/metric_tile.dart';
import '../../core/widgets/section_card.dart';
import '../../models/crop_declaration.dart';
import '../../providers/auth_controller.dart';
import '../../providers/data_providers.dart';
import '../shared/farm_logbook.dart';
import '../shared/record_breakdown.dart';

/// The member accounts and every declaration, loaded together: member supply
/// is the declarations of exactly these accounts.
final memberSupplyDataProvider = FutureProvider.autoDispose<
    ({
      CooperativeMembers? members,
      List<CropDeclaration> declarations
    })>((ref) async {
  final members = await ref.watch(cooperativeMembersProvider.future);
  final declarations = await ref.watch(allDeclarationsProvider.future);
  return (members: members, declarations: declarations);
});

/// Cooperative account: association profile, member-supply monitoring (which
/// crops members are growing and how much), and sign-out.
class CoopProfileScreen extends ConsumerWidget {
  const CoopProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(currentProfileProvider);
    final coopAsync = ref.watch(cooperativeProvider);
    final memberDataAsync = ref.watch(memberSupplyDataProvider);

    void refresh() {
      ref.invalidate(cooperativeProvider);
      ref.invalidate(allFarmersProvider);
      ref.invalidate(allDeclarationsProvider);
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Association')),
      body: RefreshIndicator(
        onRefresh: () async => refresh(),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            AsyncValueView(
              value: coopAsync,
              onRetry: () => ref.invalidate(cooperativeProvider),
              loading: const SizedBox(
                height: 60,
                child: Center(child: CircularProgressIndicator()),
              ),
              data: (coop) => Row(
                children: [
                  CircleAvatar(
                    radius: 32,
                    backgroundColor: AppColors.secondary.withValues(
                      alpha: 0.15,
                    ),
                    child: const Icon(
                      Icons.groups,
                      size: 30,
                      color: AppColors.secondary,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          coop?.name ?? 'Cooperative',
                          style: const TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          'Administered by ${profile?.fullName ?? '—'}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        if (coop != null)
                          Text(
                            'Brgy. ${coop.barangay} • ${AppConfig.municipality}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            AsyncValueView(
              value: memberDataAsync,
              onRetry: refresh,
              loading: const SizedBox(
                height: 80,
                child: Center(child: CircularProgressIndicator()),
              ),
              data: (data) {
                final members = data.members;
                if (members == null) {
                  return const EmptyState(
                    icon: Icons.groups_outlined,
                    title: 'No cooperative record',
                    message: 'This account is not linked to a cooperative '
                        'record, so there are no members to count.',
                  );
                }
                final coop = members.cooperative;
                return MetricGrid(
                  columns: 2,
                  children: [
                    MetricTile(
                      key: const ValueKey('coop-profile-members'),
                      label: 'Member accounts',
                      value: '${members.members.length}',
                      icon: Icons.groups,
                      caption: members.recordedCountMismatch == null
                          ? 'farmer accounts naming this cooperative'
                          : 'cooperative record says '
                              '${members.recordedCountMismatch}',
                      onTap: () => openFarmerBreakdown(
                        context,
                        title: 'Member accounts',
                        scope: members.scope,
                        identity: FarmerIdentity.named,
                      ),
                    ),
                    MetricTile(
                      label: 'Buy-back capacity',
                      value: coop.buyBackCapacityTons == null
                          ? 'Not recorded'
                          : Fmt.tons(coop.buyBackCapacityTons!),
                      icon: Icons.warehouse,
                      color: AppColors.tertiary,
                      caption: 'from the cooperative record',
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 16),
            Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                leading: const Icon(
                  Icons.menu_book,
                  color: AppColors.secondary,
                ),
                title: const Text('Members\' farm logbook'),
                subtitle: const Text('What members have done, and when'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const FarmLogbookScreen(membersOnly: true),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            AsyncValueView(
              value: memberDataAsync,
              onRetry: refresh,
              data: (data) => data.members == null
                  ? const SizedBox.shrink()
                  : _MemberSupply(
                      members: data.members!,
                      declarations: data.declarations,
                    ),
            ),
            const SizedBox(height: 12),
            coopAsync.maybeWhen(
              orElse: () => const SizedBox.shrink(),
              data: (coop) => coop?.contactNumber == null
                  ? const SizedBox.shrink()
                  : SectionCard(
                      title: 'Contact',
                      icon: Icons.contact_page_outlined,
                      child: Column(
                        children: [
                          InfoRow(
                            label: 'Contact person',
                            value: coop?.contactPerson ?? '—',
                            icon: Icons.person_outline,
                          ),
                          InfoRow(
                            label: 'Phone',
                            value: coop?.contactNumber ?? '—',
                            icon: Icons.phone_outlined,
                          ),
                        ],
                      ),
                    ),
            ),
            const SizedBox(height: 20),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.danger,
                side: const BorderSide(color: AppColors.danger),
              ),
              onPressed: () =>
                  ref.read(authControllerProvider.notifier).signOut(),
              icon: const Icon(Icons.logout),
              label: const Text('Sign Out'),
            ),
          ],
        ),
      ),
    );
  }
}

/// What the association's members are growing: standing declarations of the
/// member accounts only, by crop. Each row is a [DeclarationScope] tally and
/// opens exactly the plantings it adds up.
class _MemberSupply extends StatelessWidget {
  const _MemberSupply({required this.members, required this.declarations});
  final CooperativeMembers members;
  final List<CropDeclaration> declarations;

  DeclarationScope _scope({String? cropId}) => DeclarationScope.standing(
        cropId: cropId,
        farmerIds: members.memberIds,
        farmerGroup: members.groupLabel,
      );

  @override
  Widget build(BuildContext context) {
    final all = _scope().tally(declarations);
    final cropIds = {for (final d in all.declarations) d.cropId};
    final rows = [
      for (final id in cropIds)
        (cropId: id, tally: _scope(cropId: id).tally(declarations)),
    ]..sort(
        (a, b) => b.tally.expectedYieldKg.compareTo(a.tally.expectedYieldKg),
      );

    return SectionCard(
      title: 'Member supply monitoring',
      subtitle: '${all.declarationCount} standing '
          'declaration${all.declarationCount == 1 ? '' : 's'} from '
          '${all.farmerCount} of ${members.members.length} member '
          'account${members.members.length == 1 ? '' : 's'}',
      icon: Icons.insights,
      trailing: all.isEmpty ? null : const Icon(Icons.chevron_right),
      onTap: all.isEmpty
          ? null
          : () => openDeclarationBreakdown(
                context,
                title: 'Member plantings',
                scope: _scope(),
                identity: FarmerIdentity.named,
              ),
      child: rows.isEmpty
          ? const Padding(
              padding: EdgeInsets.all(8),
              child: Text('No member has a standing (Growing) declaration.'),
            )
          : Column(
              children: [
                for (final r in rows)
                  InkWell(
                    key: ValueKey('member-supply-${r.cropId}'),
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => openDeclarationBreakdown(
                      context,
                      title:
                          'Member ${CropCatalog.nameFor(r.cropId)} plantings',
                      scope: _scope(cropId: r.cropId),
                      identity: FarmerIdentity.named,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.spa,
                            size: 18,
                            color: AppColors.primary,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              CropCatalog.nameFor(r.cropId),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          // Wraps on a narrow phone instead of overflowing.
                          Flexible(
                            flex: 2,
                            child: Text(
                              '${r.tally.farmerCount} '
                              'farmer${r.tally.farmerCount == 1 ? '' : 's'} • '
                              '${r.tally.declarationCount} decl.',
                              textAlign: TextAlign.right,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text(
                            Fmt.tons(r.tally.expectedYieldTons),
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                          const Icon(Icons.chevron_right, size: 18),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}
