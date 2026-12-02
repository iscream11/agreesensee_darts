import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/metric_tile.dart';
import '../../core/widgets/section_card.dart';
import '../../providers/auth_controller.dart';
import '../cooperative/supply_projection_screen.dart';
import '../technician/tech_bagsakan_screen.dart';
import '../technician/tech_farmers_screen.dart';

/// MAO account screen, with links to the shared bagsakan and supply views and
/// the field-recording tools the MAO also has access to.
class AdminAccountScreen extends ConsumerWidget {
  const AdminAccountScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(currentProfileProvider);
    void push(Widget screen) => Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => screen));

    return Scaffold(
      appBar: AppBar(title: const Text('Account')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SectionCard(
            title: profile?.fullName ?? 'MAO Administrator',
            subtitle: profile?.role.label,
            icon: Icons.admin_panel_settings_outlined,
            child: Column(
              children: [
                InfoRow(label: 'Login ID', value: profile?.email ?? 'Not recorded'),
                InfoRow(
                    label: 'Contact number',
                    value: profile?.contactNumber ?? 'Not recorded'),
                InfoRow(
                    label: 'Office barangay',
                    value: profile?.barangay ?? 'Not recorded'),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: 'Shared tools',
            subtitle: 'Same screens and records as the Technician portal',
            icon: Icons.handyman_outlined,
            child: Column(
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.edit_note),
                  title: const Text('Field recording (register farmers, '
                      'record plantings & harvests)'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => push(const TechFarmersScreen()),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.storefront_outlined),
                  title: const Text('Bagsakan hubs & demand'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => push(const TechBagsakanScreen()),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.stacked_line_chart),
                  title: const Text('Municipal supply outlook'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => push(const SupplyProjectionScreen()),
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
