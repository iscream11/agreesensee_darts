import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/widgets/common_widgets.dart';
import '../../providers/core_providers.dart';
import '../shared/farm_logbook.dart';
import '../shared/registry_widgets.dart';
import 'admin_account_screen.dart';
import 'admin_farmers_screen.dart';
import 'admin_overview_screen.dart';
import 'admin_plantings_screen.dart';

/// The MAO / Admin portal.
///
/// Read-and-verify view over the same records the Technician portal writes:
/// it reads through the same providers (farmers, farms, declarations, logbook
/// entries, harvest reports, bagsakans) and the same [RegistrySummary]
/// computation, so a farmer a technician registers — and every total derived
/// from them — appears here identically. Uses a navigation rail on wide
/// (web/desktop) screens.
class AdminShell extends ConsumerStatefulWidget {
  const AdminShell({super.key});

  @override
  ConsumerState<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends ConsumerState<AdminShell> {
  int _index = 0;

  static const _destinations = [
    (Icons.dashboard_outlined, Icons.dashboard, 'Overview'),
    (Icons.people_outline, Icons.people, 'Farmers'),
    (Icons.grass_outlined, Icons.grass, 'Plantings'),
    (Icons.rule_outlined, Icons.rule, 'Checks'),
    (Icons.menu_book_outlined, Icons.menu_book, 'Logbook'),
    (Icons.badge_outlined, Icons.badge, 'Account'),
  ];

  void _open(int index) {
    // All tabs load at sign-in. Farmers add to the logbook all day, so opening
    // it loads the latest.
    if (_destinations[index].$3 == 'Logbook') invalidateRegistry(ref);
    setState(() => _index = index);
  }

  @override
  Widget build(BuildContext context) {
    final isDemo = ref.watch(isDemoModeProvider);
    final online = ref.watch(connectivityProvider).valueOrNull ?? true;
    final wide = MediaQuery.sizeOf(context).width >= 840;

    final tabs = <Widget>[
      AdminOverviewScreen(onOpenTab: _open),
      const AdminFarmersScreen(),
      const AdminPlantingsScreen(),
      const RegistryChecksScreen(embedded: true),
      const FarmLogbookScreen(),
      const AdminAccountScreen(),
    ];

    final body = Column(
      children: [
        if (isDemo)
          const OfflineBanner(demoMode: true)
        else if (!online)
          const OfflineBanner(),
        Expanded(child: IndexedStack(index: _index, children: tabs)),
      ],
    );

    if (wide) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _index,
              onDestinationSelected: _open,
              labelType: NavigationRailLabelType.all,
              leading: const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('MAO',
                    style: TextStyle(fontWeight: FontWeight.w900)),
              ),
              destinations: [
                for (final (icon, selected, label) in _destinations)
                  NavigationRailDestination(
                    icon: Icon(icon),
                    selectedIcon: Icon(selected),
                    label: Text(label),
                  ),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(child: body),
          ],
        ),
      );
    }

    return Scaffold(
      body: body,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _open,
        destinations: [
          for (final (icon, selected, label) in _destinations)
            NavigationDestination(
              icon: Icon(icon),
              selectedIcon: Icon(selected),
              label: label,
            ),
        ],
      ),
    );
  }
}
