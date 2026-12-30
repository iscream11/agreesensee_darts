import 'package:equatable/equatable.dart';

import '../core/utils/parsing.dart';
import 'enums.dart';

/// Part of a farmer's harvest that was sold (Supabase `bagsakan_sales`).
///
/// One row is one crop from one harvested planting, sold in one go: its own
/// quantity, price, outlet and date. A planting sold in three parts is three
/// rows, and a sale that draws on two harvests of the same crop is two rows
/// sharing a [saleGroupId], so every kilogram still traces back to its
/// Planting ID.
class BagsakanSale extends Equatable {
  const BagsakanSale({
    required this.id,
    required this.saleGroupId,
    required this.farmerId,
    required this.declarationId,
    required this.cropId,
    required this.quantityKg,
    required this.soldOn,
    this.bagsakanId,
    this.pricePerKg,
    this.channel = SalesChannel.bagsakan,
    this.buyerName,
    this.recordedBy,
    this.createdAt,
  });

  final String id;

  /// Shared by every row recorded in one submission of a form.
  final String saleGroupId;
  final String farmerId;

  /// The bagsakan it was sold at; null for a sale through another [channel]
  /// (a trader, the cooperative, own use…), or a legacy record that named no
  /// hub.
  final String? bagsakanId;

  /// The harvested planting the kilograms came from.
  final String declarationId;
  final String cropId;
  final double quantityKg;

  /// ₱ per kg actually received; null only on rows recorded before prices were
  /// kept.
  final double? pricePerKg;
  final SalesChannel channel;
  final String? buyerName;
  final DateTime soldOn;

  /// Technician or MAO who recorded the sale for the farmer; null when the
  /// farmer recorded it.
  final String? recordedBy;
  final DateTime? createdAt;

  /// What this sale brought in: quantity × price (zero when no price was kept).
  double get amount => quantityKg * (pricePerKg ?? 0);

  /// True when this sale counts as a delivery to a registered bagsakan.
  bool get isBagsakanDelivery =>
      channel == SalesChannel.bagsakan && bagsakanId != null;

  factory BagsakanSale.fromMap(Map<String, dynamic> map) => BagsakanSale(
    id: asString(map['id']),
    saleGroupId: asString(map['sale_group_id']),
    farmerId: asString(map['farmer_id']),
    bagsakanId: asStringOrNull(map['bagsakan_id']),
    declarationId: asString(map['declaration_id']),
    cropId: asString(map['crop_id']),
    quantityKg: asDouble(map['quantity_kg']),
    pricePerKg: asDoubleOrNull(map['price_per_kg']),
    channel: SalesChannel.fromWire(asStringOrNull(map['sold_to_channel'])),
    buyerName: asStringOrNull(map['buyer_name']),
    soldOn: asDateOr(map['sold_on'], DateTime.now()),
    recordedBy: asStringOrNull(map['recorded_by']),
    createdAt: asDate(map['created_at']),
  );

  Map<String, dynamic> toMap() => {
    'id': id,
    'sale_group_id': saleGroupId,
    'farmer_id': farmerId,
    'bagsakan_id': bagsakanId,
    'declaration_id': declarationId,
    'crop_id': cropId,
    'quantity_kg': quantityKg,
    'price_per_kg': pricePerKg,
    'sold_to_channel': channel.wire,
    'buyer_name': buyerName,
    'sold_on': dateOnlyToWire(soldOn),
    'recorded_by': recordedBy,
    'created_at': dateToWire(createdAt),
  };

  @override
  List<Object?> get props => [
    id,
    saleGroupId,
    farmerId,
    bagsakanId,
    declarationId,
    cropId,
    quantityKg,
    pricePerKg,
    channel,
    buyerName,
    soldOn,
    recordedBy,
  ];
}
