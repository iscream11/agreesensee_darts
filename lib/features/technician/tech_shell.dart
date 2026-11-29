import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/widgets/common_widgets.dart';
import '../../providers/core_providers.dart';
import '../cooperative/supply_projection_screen.dart';
import 'tech_bagsakan_screen.dart';
import 'tech_dashboard_screen.dart';
import 'tech_farmers_screen.dart';
import 'tech_profile_screen.dart';

/// The Agricultural Technician & MAO mobile portal scaffold.
///
/// Hosts:
/// 1. Overview — field actions & per-bagsakan planting clearance advisory
/// 2. Farmers  — register farmer accounts, record plantings (gn tanom) and
///               harvest drop-offs (gn bagsak / last nga anihan)
/// 3. Bagsakan — technician-managed trading post hubs & demand vs. supply
/// 4. Supply   — municipal 12-week supply curves & heatmaps
/// 5. Account  — technician profile & permissions
class TechnicianShell extends ConsumerStatefulWidget {
  const TechnicianShell({super.key});

  @override
  ConsumerState<TechnicianShell> createState() => _TechnicianShellState();
}

class _TechnicianShellState extends ConsumerState<TechnicianShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final isDemo = ref.watch(isDemoModeProvider);
    final online = ref.watch(connectivityProvider).valueOrNull ?? true;

    final tabs = <Widget>[
      TechDashboardScreen(onNavigateTab: (i) => setState(() => _index = i)),
      const TechFarmersScreen(),
      const TechBagsakanScreen(),
      const SupplyProjectionScreen(),
      const TechProfileScreen(),
    ];

    return Scaffold(
      body: Column(
        children: [
          if (isDemo)
            const OfflineBanner(demoMode: true)
          else if (!online)
            const OfflineBanner(),
          Expanded(child: IndexedStack(index: _index, children: tabs)),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.dashboard_outlined),
            selectedIcon: Icon(Icons.dashboard),
            label: 'Overview',
          ),
          NavigationDestination(
            icon: Icon(Icons.people_outline),
            selectedIcon: Icon(Icons.people),
            label: 'Farmers',
          ),
          NavigationDestination(
            icon: Icon(Icons.storefront_outlined),
            selectedIcon: Icon(Icons.storefront),
            label: 'Bagsakan',
          ),
          NavigationDestination(
            icon: Icon(Icons.stacked_line_chart_outlined),
            selectedIcon: Icon(Icons.stacked_line_chart),
            label: 'Supply',
          ),
          NavigationDestination(
            icon: Icon(Icons.badge_outlined),
            selectedIcon: Icon(Icons.badge),
            label: 'Account',
          ),
        ],
      ),
    );
  }
}
