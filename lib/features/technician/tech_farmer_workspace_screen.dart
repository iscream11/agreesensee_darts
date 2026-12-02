import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_colors.dart';
import '../../core/utils/rsbsa.dart';
import '../../models/profile.dart';
import '../../providers/auth_controller.dart';
import '../farmer/advisory_screen.dart';
import '../farmer/dashboard_screen.dart';
import '../farmer/declarations_screen.dart';
import '../farmer/profile_screen.dart';
import '../farmer/records_screen.dart';

/// Opens the full Farmer portal for [farmer], operated by the signed-in
/// Technician / MAO / BAW.
///
/// Everything a farmer can do in their own module works here on the farmer's
/// behalf: declaring crops (with the live saturation guardrail), the crop
/// calendar, the activity logbook and expense ledger, calamity reports, harvest
/// / production reports, advisory and suitability, and the farm profile. Data
/// is read from and written to the farmer's records, while crop declarations and
/// production reports are stamped with the technician as `recorded_by`.
///
/// The acting farmer is set before the route is pushed and cleared once it
/// closes, however it closes (back button, system back, or the Exit button).
Future<void> openFarmerWorkspace(BuildContext context, Profile farmer) async {
  final container = ProviderScope.containerOf(context, listen: false);
  container.read(actingFarmerProvider.notifier).state = farmer;
  try {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TechFarmerWorkspaceScreen(farmer: farmer),
      ),
    );
  } finally {
    // Only clear if nothing else has since taken over the context.
    if (container.read(actingFarmerProvider)?.id == farmer.id) {
      container.read(actingFarmerProvider.notifier).state = null;
    }
  }
}

class TechFarmerWorkspaceScreen extends ConsumerStatefulWidget {
  const TechFarmerWorkspaceScreen({super.key, required this.farmer});

  final Profile farmer;

  @override
  ConsumerState<TechFarmerWorkspaceScreen> createState() =>
      _TechFarmerWorkspaceScreenState();
}

class _TechFarmerWorkspaceScreenState
    extends ConsumerState<TechFarmerWorkspaceScreen> {
  int _index = 0;

  static const _tabs = <Widget>[
    FarmerDashboardScreen(),
    DeclarationsScreen(),
    AdvisoryScreen(),
    RecordsScreen(),
    FarmerProfileScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    // Guard: the farmer screens below resolve their subject from the acting
    // farmer. Until it is set (it is set before this route is pushed) render
    // nothing rather than briefly showing the technician's own empty data.
    final acting = ref.watch(actingFarmerProvider);
    final ready = acting?.id == widget.farmer.id;

    return Scaffold(
      body: Column(
        children: [
          _ActingBanner(
            farmer: acting ?? widget.farmer,
            onExit: () => Navigator.of(context).maybePop(),
          ),
          Expanded(
            child: ready
                // The banner already sits under the status bar; stop each
                // tab's AppBar from reserving that space a second time.
                ? MediaQuery.removePadding(
                    context: context,
                    removeTop: true,
                    child: IndexedStack(index: _index, children: _tabs),
                  )
                : const Center(child: CircularProgressIndicator()),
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

/// Persistent strip making it unmistakable whose records are being edited.
class _ActingBanner extends StatelessWidget {
  const _ActingBanner({required this.farmer, required this.onExit});

  final Profile farmer;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.primary,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
          child: Row(
            children: [
              const Icon(Icons.assignment_ind, color: Colors.white, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Acting for ${farmer.fullName}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                    Text(
                      'Brgy. ${farmer.barangay ?? '—'}'
                      '${farmer.rsbsaNumber != null ? ' • RSBSA ${Rsbsa.displayLabel(farmer.rsbsaNumber!)}' : ''}'
                      ' • Changes are saved to this farmer\'s records',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.85),
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: Colors.white),
                onPressed: onExit,
                icon: const Icon(Icons.close, size: 18),
                label: const Text('Exit'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
