import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/widgets/common_widgets.dart';
import '../../providers/alert_providers.dart';
import '../../providers/app_actions.dart';
import '../../providers/core_providers.dart';
import '../../providers/data_providers.dart';
import 'advisory_screen.dart';
import 'dashboard_screen.dart';
import 'declarations_screen.dart';
import 'profile_screen.dart';
import 'records_screen.dart';

/// The Farmer portal scaffold. Hosts the five primary destinations in an
/// [IndexedStack] (so each tab keeps its state) under a Material 3
/// [NavigationBar]. Covers study Objectives 1, 2, and 4.
class FarmerShell extends ConsumerStatefulWidget {
  const FarmerShell({super.key});

  @override
  ConsumerState<FarmerShell> createState() => _FarmerShellState();
}

class _FarmerShellState extends ConsumerState<FarmerShell>
    with WidgetsBindingObserver {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Build the first set of reminders once the first frame is up.
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncNotifications());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from the background: the records may have changed on the server
  /// (a technician reviewed a report, other farmers declared crops), so read
  /// them again — the alerts and reminders follow.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshFromServer();
  }

  void _refreshFromServer() {
    ref.invalidate(allDeclarationsProvider);
    ref.invalidate(declarationsProvider);
    ref.invalidate(plannedActivitiesProvider);
    ref.invalidate(calamityProvider);
    ref.invalidate(allDemandSignalsProvider);
    _syncPhotos();
  }

  Future<void> _syncNotifications() async {
    try {
      await ref.read(alertCoordinatorProvider).process();
    } on Object {
      // Reminders are a convenience; a failure here must never break the app.
    }
  }

  /// Uploads photos taken without signal. Quiet: nothing to do is the usual case.
  Future<void> _syncPhotos() async {
    try {
      await ref.read(appActionsProvider).syncPendingPhotos();
    } on Object {
      // Still offline or the server refused; they stay on the phone for next time.
    }
  }

  static const _tabs = <Widget>[
    FarmerDashboardScreen(),
    DeclarationsScreen(),
    AdvisoryScreen(),
    RecordsScreen(),
    FarmerProfileScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    final isDemo = ref.watch(isDemoModeProvider);
    final online = ref.watch(connectivityProvider).valueOrNull ?? true;

    // Whenever the alerts change — a task became due, a crop turned risky, a
    // report was decided — rebuild the phone's reminders and announce what is new.
    ref.listen(alertsProvider, (_, next) {
      if (next.hasValue) _syncNotifications();
    });
    // The connection came back: send the photos that were waiting for it.
    ref.listen(connectivityProvider, (prev, next) {
      if (next.valueOrNull == true && prev?.valueOrNull == false) {
        _refreshFromServer();
      }
    });

    return Scaffold(
      body: Column(
        children: [
          if (isDemo)
            const OfflineBanner(demoMode: true)
          else if (!online)
            const OfflineBanner(),
          Expanded(
            child: IndexedStack(index: _index, children: _tabs),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(
              icon: Icon(Icons.dashboard_outlined),
              selectedIcon: Icon(Icons.dashboard),
              label: 'Home'),
          NavigationDestination(
              icon: Icon(Icons.eco_outlined),
              selectedIcon: Icon(Icons.eco),
              label: 'Crops'),
          NavigationDestination(
              icon: Icon(Icons.insights_outlined),
              selectedIcon: Icon(Icons.insights),
              label: 'Advisory'),
          NavigationDestination(
              icon: Icon(Icons.event_note_outlined),
              selectedIcon: Icon(Icons.event_note),
              label: 'Activity'),
          NavigationDestination(
              icon: Icon(Icons.person_outline),
              selectedIcon: Icon(Icons.person),
              label: 'Account'),
        ],
      ),
    );
  }
}
