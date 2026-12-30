import '../../models/bagsakan_sale.dart';
import '../../models/crop_declaration.dart';
import '../../models/enums.dart';
import '../../models/production_report.dart';
import '../constants/app_constants.dart';
import '../utils/parsing.dart';
import 'available_yield.dart';

const double _epsilon = 1e-6;

/// One sale of part of a harvest, as typed into the form: its own quantity,
/// price, outlet and date.
class SaleDraft {
  const SaleDraft({
    this.quantityKg,
    this.pricePerKg,
    this.channel = SalesChannel.bagsakan,
    this.bagsakanId,
    this.buyerName,
    required this.soldOn,
  });

  final double? quantityKg;
  final double? pricePerKg;
  final SalesChannel channel;

  /// Used only when [channel] is the bagsakan channel.
  final String? bagsakanId;
  final String? buyerName;
  final DateTime soldOn;

  /// quantity × price, zero until both are typed.
  double get amount => (quantityKg ?? 0) * (pricePerKg ?? 0);
}

/// One crop on the harvest form: the yield and loss entered once, and every
/// sale made from it.
class HarvestLine {
  const HarvestLine({
    required this.declaration,
    required this.sales,
    this.yieldKg,
    this.lossKg = 0,
    this.existingReport,
    this.previousSales = const [],
  });

  final CropDeclaration declaration;

  /// The yield typed, for a planting with no harvest report yet. Ignored when
  /// [existingReport] is set — that report keeps its yield and loss.
  final double? yieldKg;
  final double lossKg;
  final ProductionReport? existingReport;

  /// Sales already recorded from this planting.
  final List<BagsakanSale> previousSales;
  final List<SaleDraft> sales;

  String get cropId => declaration.cropId;
  String get cropName => CropCatalog.nameFor(cropId);

  /// Yield after losses: what can be sold.
  double get netKg {
    final r = existingReport;
    final net = r != null
        ? r.actualYieldKg - r.lossKg
        : (yieldKg ?? 0) - lossKg;
    return net > 0 ? net : 0;
  }

  double get soldBeforeKg =>
      previousSales.fold(0.0, (s, x) => s + x.quantityKg);

  double get soldNowKg => sales.fold(0.0, (s, x) => s + (x.quantityKg ?? 0));

  /// What is still unsold after this submission. Negative when the sales and
  /// the loss together exceed the yield.
  double get remainingKg {
    final r = existingReport;
    final total = r != null ? r.actualYieldKg : (yieldKg ?? 0);
    final loss = r != null ? r.lossKg : lossKg;
    return total - loss - soldBeforeKg - soldNowKg;
  }

  double get salesAmount => sales.fold(0.0, (s, x) => s + x.amount);

  /// Why this crop cannot be saved yet, or null when it can. Worded for the
  /// farmer; the database function enforces the same rules again.
  String? problem(DateTime today) {
    final name = cropName;
    final day = DateTime(today.year, today.month, today.day);
    if (existingReport == null) {
      if ((yieldKg ?? 0) <= 0) {
        return 'Enter the actual yield of $name (above 0 kg).';
      }
      if (lossKg < 0) return 'The loss of $name cannot be negative.';
    }
    if (sales.isEmpty) return 'Add at least one sale for $name.';
    for (final s in sales) {
      if ((s.quantityKg ?? 0) <= 0) {
        return 'Enter a quantity sold above 0 kg for $name.';
      }
      if ((s.pricePerKg ?? 0) <= 0) {
        return 'Enter a selling price above ₱0 for $name.';
      }
      if (DateTime(s.soldOn.year, s.soldOn.month, s.soldOn.day).isAfter(day)) {
        return 'The sale date for $name cannot be in the future.';
      }
      if (s.channel == SalesChannel.bagsakan && s.bagsakanId == null) {
        return 'Choose which bagsakan $name was sold at.';
      }
    }
    if (remainingKg < -_epsilon) {
      final total = existingReport?.actualYieldKg ?? yieldKg ?? 0;
      return 'Sold plus lost cannot exceed the ${_kg(total)} kg harvested of '
          '$name (${_kg(-remainingKg)} kg too many).';
    }
    return null;
  }

  Map<String, dynamic> toRpc() => {
    'declaration_id': declaration.id,
    if (existingReport == null) ...{'yield_kg': yieldKg, 'loss_kg': lossKg},
    'sales': [
      for (final s in sales)
        {
          'quantity_kg': s.quantityKg,
          'price_per_kg': s.pricePerKg,
          'channel': s.channel.wire,
          'bagsakan_id': s.channel == SalesChannel.bagsakan
              ? s.bagsakanId
              : null,
          'buyer_name': s.buyerName,
          'sold_on': dateOnlyToWire(s.soldOn),
        },
    ],
  };
}

/// Everything the harvest form saves in one go: a harvest report per planting
/// (once) and every sale made from it.
class HarvestSubmission {
  const HarvestSubmission({
    required this.farmerId,
    required this.harvestDate,
    required this.lines,
    this.notes,
  });

  final String farmerId;
  final DateTime harvestDate;
  final String? notes;
  final List<HarvestLine> lines;

  double get totalSales => lines.fold(0.0, (s, l) => s + l.salesAmount);

  /// The first thing wrong with the form, or null when it can be saved.
  String? problem(DateTime today) {
    if (lines.isEmpty) return 'Select at least one crop that was harvested.';
    final day = DateTime(today.year, today.month, today.day);
    if (DateTime(
      harvestDate.year,
      harvestDate.month,
      harvestDate.day,
    ).isAfter(day)) {
      return 'The harvest date cannot be in the future.';
    }
    for (final l in lines) {
      final p = l.problem(today);
      if (p != null) return p;
    }
    return null;
  }

  List<Map<String, dynamic>> toRpcLines() => [for (final l in lines) l.toRpc()];

  /// The records this submission produces — what the database function writes
  /// in live mode, and what offline demo mode writes to the device. Throws
  /// [SaleRejected] if [problem] is not null.
  HarvestOutcome build({
    required String saleGroupId,
    required String Function() newId,
    String? recordedBy,
    DateTime? now,
  }) {
    final stamp = now ?? DateTime.now();
    final problem = this.problem(stamp);
    if (problem != null) throw SaleRejected(problem);

    final reports = <ProductionReport>[];
    final sales = <BagsakanSale>[];
    final declarations = <CropDeclaration>[];

    for (final l in lines) {
      final newSales = [
        for (final s in l.sales)
          BagsakanSale(
            id: newId(),
            saleGroupId: saleGroupId,
            farmerId: farmerId,
            bagsakanId: s.channel == SalesChannel.bagsakan
                ? s.bagsakanId
                : null,
            declarationId: l.declaration.id,
            cropId: l.cropId,
            quantityKg: s.quantityKg!,
            pricePerKg: s.pricePerKg,
            channel: s.channel,
            buyerName: (s.buyerName ?? '').trim().isEmpty
                ? null
                : s.buyerName!.trim(),
            soldOn: s.soldOn,
            recordedBy: recordedBy,
            createdAt: stamp,
          ),
      ];
      sales.addAll(newSales);

      // The report's own price, channel and bagsakan summarise its sales, so
      // every screen that still reads the report shows the weighted price and
      // the main outlet.
      final all = [...l.previousSales, ...newSales];
      final priced = all.where((s) => s.pricePerKg != null).toList();
      final pricedKg = priced.fold(0.0, (s, x) => s + x.quantityKg);
      final avgPrice = pricedKg <= 0
          ? 0.0
          : priced.fold(0.0, (s, x) => s + x.amount) / pricedKg;
      BagsakanSale? biggest(Iterable<BagsakanSale> from) {
        BagsakanSale? best;
        for (final s in from) {
          if (best == null ||
              s.quantityKg > best.quantityKg ||
              (s.quantityKg == best.quantityKg &&
                  s.soldOn.isAfter(best.soldOn))) {
            best = s;
          }
        }
        return best;
      }

      final top = biggest(all)!;
      final topHub = biggest(all.where((s) => s.bagsakanId != null));

      final base =
          l.existingReport ??
          ProductionReport(
            id: newId(),
            declarationId: l.declaration.id,
            farmerId: farmerId,
            actualYieldKg: l.yieldKg!,
            actualPricePerKg: 0,
            harvestedOn: harvestDate,
            lossKg: l.lossKg,
            recordedBy: recordedBy,
            notes: (notes ?? '').trim().isEmpty ? null : notes!.trim(),
            createdAt: stamp,
          );
      reports.add(
        ProductionReport(
          id: base.id,
          declarationId: base.declarationId,
          farmerId: base.farmerId,
          actualYieldKg: base.actualYieldKg,
          actualPricePerKg: avgPrice,
          harvestedOn: base.harvestedOn,
          lossKg: base.lossKg,
          soldToChannel: top.channel,
          buyerName: top.buyerName,
          bagsakanId: top.channel == SalesChannel.bagsakan
              ? top.bagsakanId
              : null,
          recordedBy: base.recordedBy,
          notes: base.notes,
          createdAt: base.createdAt,
        ),
      );
      declarations.add(
        l.declaration.copyWith(
          status: DeclarationStatus.harvested,
          bagsakanId: topHub?.bagsakanId ?? l.declaration.bagsakanId,
        ),
      );
    }
    return HarvestOutcome(
      reports: reports,
      sales: sales,
      declarations: declarations,
    );
  }
}

/// What a [HarvestSubmission] writes.
class HarvestOutcome {
  const HarvestOutcome({
    required this.reports,
    required this.sales,
    required this.declarations,
  });

  final List<ProductionReport> reports;
  final List<BagsakanSale> sales;
  final List<CropDeclaration> declarations;
}

String _kg(double kg) {
  final rounded = (kg * 100).round() / 100;
  return rounded == rounded.roundToDouble()
      ? rounded.toStringAsFixed(0)
      : rounded.toString();
}
