import '../../models/bagsakan_sale.dart';
import '../../models/crop_declaration.dart';
import '../../models/production_report.dart';
import '../constants/app_constants.dart';

/// Rounding slack for kilogram comparisons, so 30.0000001 kg counts as 30 kg.
const double _epsilon = 1e-6;

/// A sale the stock does not allow: a quantity of zero or less, more than the
/// farmer has, or a crop listed twice. [message] is written for the farmer.
class SaleRejected implements Exception {
  const SaleRejected(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Kilograms of one crop sold, and the price per kg they brought.
class SaleLine {
  const SaleLine({required this.kg, required this.pricePerKg});
  final double kg;
  final double pricePerKg;
}

/// One harvested planting and how much of it is left to sell.
class YieldLot {
  const YieldLot({
    required this.declarationId,
    required this.cropId,
    required this.harvestedOn,
    required this.harvestedKg,
    required this.soldKg,
    this.plantingId,
  });

  final String declarationId;
  final String cropId;
  final String? plantingId;
  final DateTime harvestedOn;

  /// Actual yield minus loss, never below zero.
  final double harvestedKg;
  final double soldKg;

  double get remainingKg => harvestedKg - soldKg;
}

/// A farmer's stock of one crop across every harvest of it.
class CropStock {
  const CropStock({required this.cropId, required this.lots});

  final String cropId;

  /// Oldest harvest first — the order a sale draws on them.
  final List<YieldLot> lots;

  String get cropName => CropCatalog.nameFor(cropId);
  double get harvestedKg => lots.fold(0, (s, l) => s + l.harvestedKg);
  double get soldKg => lots.fold(0, (s, l) => s + l.soldKg);

  double get availableKg {
    final left = lots.fold<double>(
      0,
      (s, l) => s + (l.remainingKg > 0 ? l.remainingKg : 0),
    );
    return left < _epsilon ? 0 : left;
  }
}

/// What a farmer still has to sell, per crop:
///
///     available = harvested yield − loss − sold at bagsakans
///
/// This is the Dart twin of the `farmer_available_yield` view and the
/// `record_bagsakan_sales` function in migration 010. The app reads stock from
/// it, and in offline demo mode it is also what checks and allocates a sale.
/// Nothing stores the available figure, so every bagsakan form reads the same
/// number.
class AvailableYield {
  AvailableYield._(this.farmerId, this.byCrop);

  factory AvailableYield.from({
    required String farmerId,
    required Iterable<ProductionReport> reports,
    required Iterable<CropDeclaration> declarations,
    required Iterable<BagsakanSale> sales,
  }) {
    final declById = {for (final d in declarations) d.id: d};
    final soldByDecl = <String, double>{};
    for (final s in sales) {
      if (s.farmerId != farmerId) continue;
      soldByDecl[s.declarationId] =
          (soldByDecl[s.declarationId] ?? 0) + s.quantityKg;
    }

    // One lot per harvested planting (a planting has one harvest report).
    final harvestedByDecl = <String, double>{};
    final harvestedOn = <String, DateTime>{};
    for (final r in reports) {
      if (r.farmerId != farmerId) continue;
      if (!declById.containsKey(r.declarationId)) continue;
      final net = r.actualYieldKg - r.lossKg;
      harvestedByDecl[r.declarationId] =
          (harvestedByDecl[r.declarationId] ?? 0) + (net > 0 ? net : 0);
      final prev = harvestedOn[r.declarationId];
      if (prev == null || r.harvestedOn.isBefore(prev)) {
        harvestedOn[r.declarationId] = r.harvestedOn;
      }
    }

    final lotsByCrop = <String, List<YieldLot>>{};
    for (final entry in harvestedByDecl.entries) {
      final d = declById[entry.key]!;
      lotsByCrop
          .putIfAbsent(d.cropId, () => [])
          .add(
            YieldLot(
              declarationId: d.id,
              cropId: d.cropId,
              plantingId: d.plantingId,
              harvestedOn: harvestedOn[d.id]!,
              harvestedKg: entry.value,
              soldKg: soldByDecl[d.id] ?? 0,
            ),
          );
    }
    final byCrop = <String, CropStock>{};
    for (final entry in lotsByCrop.entries) {
      final lots = entry.value
        ..sort((a, b) {
          final byDate = a.harvestedOn.compareTo(b.harvestedOn);
          return byDate != 0
              ? byDate
              : a.declarationId.compareTo(b.declarationId);
        });
      byCrop[entry.key] = CropStock(cropId: entry.key, lots: lots);
    }
    return AvailableYield._(farmerId, byCrop);
  }

  final String farmerId;
  final Map<String, CropStock> byCrop;

  double availableFor(String cropId) => byCrop[cropId]?.availableKg ?? 0;

  /// Every catalog crop in catalog order, each with its stock (empty when the
  /// farmer has never harvested it).
  List<CropStock> get allCrops => [
    for (final c in CropCatalog.crops)
      byCrop[c.id] ?? CropStock(cropId: c.id, lots: const []),
  ];

  /// Why [quantityKg] of [cropId] cannot be sold, or null when it can.
  String? problemWith(String cropId, double? quantityKg) {
    final name = CropCatalog.nameFor(cropId);
    if (quantityKg == null || quantityKg.isNaN) {
      return 'Enter how many kg of $name were sold';
    }
    if (quantityKg <= 0) return 'Enter a quantity above 0 kg';
    final available = availableFor(cropId);
    if (quantityKg > available + _epsilon) {
      return 'Only ${_kg(available)} kg of $name is available';
    }
    return null;
  }

  /// Splits a sale into rows, oldest harvest first, after checking every
  /// quantity. Throws [SaleRejected] without allocating anything if any line
  /// is invalid — the same all-or-nothing rule as the database function.
  List<BagsakanSale> allocate({
    required String saleGroupId,
    required String bagsakanId,
    required DateTime soldOn,
    required Map<String, SaleLine> quantities,
    required String Function() newId,
    String? recordedBy,
    DateTime? now,
  }) {
    if (quantities.isEmpty) {
      throw const SaleRejected('Select at least one crop that was sold.');
    }
    final today = DateTime.now();
    if (DateTime(
      soldOn.year,
      soldOn.month,
      soldOn.day,
    ).isAfter(DateTime(today.year, today.month, today.day))) {
      throw const SaleRejected('The sale date cannot be in the future.');
    }
    for (final e in quantities.entries) {
      final problem = problemWith(e.key, e.value.kg);
      if (problem != null) throw SaleRejected('$problem.');
      if (e.value.pricePerKg.isNaN || e.value.pricePerKg <= 0) {
        throw SaleRejected(
            'Enter a selling price above 0 for ${CropCatalog.nameFor(e.key)}.');
      }
    }

    final rows = <BagsakanSale>[];
    for (final e in quantities.entries) {
      var left = e.value.kg;
      for (final lot in byCrop[e.key]!.lots) {
        if (left <= _epsilon) break;
        if (lot.remainingKg <= _epsilon) continue;
        final take = left < lot.remainingKg ? left : lot.remainingKg;
        rows.add(
          BagsakanSale(
            id: newId(),
            saleGroupId: saleGroupId,
            farmerId: farmerId,
            bagsakanId: bagsakanId,
            declarationId: lot.declarationId,
            cropId: e.key,
            quantityKg: take,
            pricePerKg: e.value.pricePerKg,
            soldOn: soldOn,
            recordedBy: recordedBy,
            createdAt: now ?? DateTime.now(),
          ),
        );
        left -= take;
      }
    }
    return rows;
  }

  static String _kg(double kg) {
    final rounded = (kg * 100).round() / 100;
    return rounded == rounded.roundToDouble()
        ? rounded.toStringAsFixed(0)
        : rounded.toString();
  }
}
