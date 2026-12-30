import '../../models/bagsakan_sale.dart';
import '../../models/enums.dart';
import '../../models/production_report.dart';

/// What each bagsakan received, from the sales recorded against each harvest.
///
/// A harvest report says what a planting yielded; its sales say where each
/// part went. For a bagsakan's supply-versus-demand, only the parts sold at a
/// registered bagsakan are deliveries to it, so a harvest with sales becomes
/// one delivery per bagsakan: the kilograms sold there, at their weighted
/// price, dated by the latest sale. Parts sold through a trader, the
/// cooperative or kept at home are not deliveries to any bagsakan.
///
/// A harvest report that has no sales rows at all (recorded before sales were
/// kept, on a database without migration 011) is returned unchanged, so its
/// single bagsakan and yield still count.
List<ProductionReport> bagsakanDeliveries({
  required List<ProductionReport> reports,
  required List<BagsakanSale> sales,
}) {
  final byDeclaration = <String, List<BagsakanSale>>{};
  for (final s in sales) {
    byDeclaration.putIfAbsent(s.declarationId, () => []).add(s);
  }

  final out = <ProductionReport>[];
  for (final r in reports) {
    final own = byDeclaration[r.declarationId];
    if (own == null || own.isEmpty) {
      out.add(r);
      continue;
    }
    final byHub = <String, List<BagsakanSale>>{};
    for (final s in own.where((s) => s.isBagsakanDelivery)) {
      byHub.putIfAbsent(s.bagsakanId!, () => []).add(s);
    }
    for (final e in byHub.entries) {
      final kg = e.value.fold(0.0, (t, s) => t + s.quantityKg);
      final priced = e.value.where((s) => s.pricePerKg != null).toList();
      final pricedKg = priced.fold(0.0, (t, s) => t + s.quantityKg);
      final price = pricedKg <= 0
          ? r.actualPricePerKg
          : priced.fold(0.0, (t, s) => t + s.amount) / pricedKg;
      final latest = e.value
          .map((s) => s.soldOn)
          .reduce((a, b) => a.isAfter(b) ? a : b);
      out.add(ProductionReport(
        id: '${r.id}:${e.key}',
        declarationId: r.declarationId,
        farmerId: r.farmerId,
        actualYieldKg: kg,
        actualPricePerKg: price,
        harvestedOn: latest,
        soldToChannel: SalesChannel.bagsakan,
        bagsakanId: e.key,
        buyerName: e.value.first.buyerName,
        recordedBy: r.recordedBy,
        notes: r.notes,
        createdAt: r.createdAt,
      ));
    }
  }
  return out;
}
