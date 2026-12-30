import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/async_value_view.dart';
import '../../core/widgets/section_card.dart';
import '../../models/bagsakan.dart';
import '../../models/bagsakan_sale.dart';
import '../../providers/auth_controller.dart';
import '../../providers/data_providers.dart';
import '../shared/bagsakan_sale_sheet.dart';
import 'production_report_sheet.dart';

/// The farmer's harvest stock and where it was sold.
///
/// Shows the available yield per crop, one "Record sale" form per registered
/// bagsakan, and every sale already recorded. A sale at any bagsakan comes off
/// the same available yield.
class BagsakanSalesTab extends ConsumerWidget {
  const BagsakanSalesTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final farmer = ref.watch(farmerContextProvider);
    if (farmer == null) return const SizedBox.shrink();

    final stockAsync = ref.watch(availableYieldProvider(farmer.id));
    final bagsakans = ref.watch(bagsakansProvider).valueOrNull ?? const [];
    final sales =
        ref.watch(bagsakanSalesForFarmerProvider(farmer.id)).valueOrNull ??
        const <BagsakanSale>[];
    final theme = Theme.of(context);

    Future<void> refresh() async {
      ref.invalidate(productionForFarmerProvider(farmer.id));
      ref.invalidate(declarationsForFarmerProvider(farmer.id));
      ref.invalidate(bagsakanSalesForFarmerProvider(farmer.id));
      ref.invalidate(bagsakansProvider);
    }

    return RefreshIndicator(
      onRefresh: refresh,
      child: AsyncValueView(
        value: stockAsync,
        onRetry: refresh,
        data: (stock) {
          final harvested = stock.allCrops
              .where((c) => c.harvestedKg > 0)
              .toList();
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              FilledButton.icon(
                key: const ValueKey('sales-record-harvest'),
                onPressed: () =>
                    showHarvestSalesSheet(context, farmerId: farmer.id),
                icon: const Icon(Icons.add_chart),
                label: const Text('Record harvest & sales'),
              ),
              const SizedBox(height: 14),
              SectionCard(
                title: 'Available yield',
                subtitle: 'Harvested minus losses and sales, in kg',
                icon: Icons.inventory_2_outlined,
                child: harvested.isEmpty
                    ? Text(
                        'No harvest recorded yet. Record a harvest on a '
                        'planting and its yield shows here, ready to sell.',
                        style: theme.textTheme.bodySmall,
                      )
                    : Column(
                        children: [
                          for (final c in harvested)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      c.cropName,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    '${Fmt.number(c.availableKg)} kg',
                                    key: ValueKey(
                                      'stock-available-${c.cropId}',
                                    ),
                                    style: TextStyle(
                                      fontWeight: FontWeight.w800,
                                      color: c.availableKg > 0
                                          ? AppColors.primary
                                          : theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    'of ${Fmt.number(c.harvestedKg)} kg',
                                    style: theme.textTheme.labelSmall,
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
              ),
              const SizedBox(height: 14),
              SectionCard(
                title: 'Sell at a bagsakan',
                subtitle: 'Each trading post has its own form',
                icon: Icons.storefront,
                child: bagsakans.isEmpty
                    ? Text(
                        'No bagsakan is registered yet. Your agricultural '
                        'technician registers them.',
                        style: theme.textTheme.bodySmall,
                      )
                    : Column(
                        children: [
                          for (final b in bagsakans)
                            ListTile(
                              key: ValueKey('sell-at-${b.id}'),
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.storefront_outlined),
                              title: Text(
                                b.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text('Brgy. ${b.barangay}'),
                              // The theme's buttons are full width; a full-
                              // width trailing button squeezed the name to one
                              // letter per line.
                              trailing: FilledButton.tonal(
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size(0, 44),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 14),
                                  textStyle: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700),
                                ),
                                onPressed: () => showBagsakanSaleSheet(
                                  context,
                                  bagsakan: b,
                                  farmerId: farmer.id,
                                ),
                                child: const Text('Record sale'),
                              ),
                            ),
                        ],
                      ),
              ),
              const SizedBox(height: 14),
              SectionCard(
                title: 'Sales recorded',
                icon: Icons.receipt_long_outlined,
                child: sales.isEmpty
                    ? Text(
                        'No sales recorded yet.',
                        style: theme.textTheme.bodySmall,
                      )
                    : _SalesHistory(sales: sales, bagsakans: bagsakans),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SalesHistory extends StatelessWidget {
  const _SalesHistory({required this.sales, required this.bagsakans});

  final List<BagsakanSale> sales;
  final List<Bagsakan> bagsakans;

  @override
  Widget build(BuildContext context) {
    final names = {for (final b in bagsakans) b.id: b.name};
    // A sale spanning two harvests is stored as two rows; show it as one line
    // per crop per submission.
    final lines = <String, ({BagsakanSale first, double kg})>{};
    for (final s in sales) {
      final key = '${s.saleGroupId}|${s.cropId}';
      final prev = lines[key];
      lines[key] = (
        first: prev?.first ?? s,
        kg: (prev?.kg ?? 0) + s.quantityKg,
      );
    }
    final ordered = lines.values.toList()
      ..sort((a, b) => b.first.soldOn.compareTo(a.first.soldOn));

    return Column(
      children: [
        for (final l in ordered)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(
              '${CropCatalog.nameFor(l.first.cropId)} • '
              '${Fmt.number(l.kg)} kg',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              '${names[l.first.bagsakanId] ?? 'Bagsakan'} • '
              '${Fmt.date(l.first.soldOn)}',
            ),
          ),
      ],
    );
  }
}
