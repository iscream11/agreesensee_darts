import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/metric_tile.dart';
import '../../core/widgets/section_card.dart';
import '../../providers/auth_controller.dart';
import '../../providers/data_providers.dart';

/// Account & coverage screen for the Technician / MAO mobile portal.
class TechProfileScreen extends ConsumerWidget {
  const TechProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(currentProfileProvider);
    final farmers = ref.watch(allFarmersProvider).valueOrNull ?? const [];
    final bagsakans = ref.watch(bagsakansProvider).valueOrNull ?? const [];

    return Scaffold(
      appBar: AppBar(title: const Text('Technician Account')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SectionCard(
            title: profile?.fullName ?? 'Agricultural Technician',
            subtitle: profile?.role.label ?? 'Technician',
            icon: Icons.badge_outlined,
            child: Column(
              children: [
                InfoRow(label: 'Role', value: profile?.role.label ?? '—'),
                InfoRow(label: 'Email', value: profile?.email ?? '—'),
                InfoRow(
                    label: 'Assigned Barangay',
                    value: profile?.barangay ?? 'All Barangays'),
                InfoRow(
                    label: 'Contact Number',
                    value: profile?.contactNumber ?? '—'),
                InfoRow(
                    label: 'Farmers in Roster', value: '${farmers.length}'),
                InfoRow(
                    label: 'Registered Bagsakans',
                    value: '${bagsakans.length}'),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: 'Field Recording Permissions',
            icon: Icons.verified_user_outlined,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _PermissionItem(
                  text:
                      'Register and verify farmer accounts directly during field interviews.',
                ),
                _PermissionItem(
                  text:
                      'Add and update official Bagsakan hubs and their per-crop demand capacities.',
                ),
                _PermissionItem(
                  text:
                      'Record farmer crop plantings (Gn Tanom) and harvest deliveries (Gn Bagsak) on behalf of farmers.',
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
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
    );
  }
}

class _PermissionItem extends StatelessWidget {
  const _PermissionItem({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.check_circle, size: 16, color: AppColors.success),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
      ),
    );
  }
}
