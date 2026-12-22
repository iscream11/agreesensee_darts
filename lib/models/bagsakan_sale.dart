import 'package:equatable/equatable.dart';

import '../core/utils/parsing.dart';

/// Part of a farmer's harvest sold at a bagsakan (Supabase `bagsakan_sales`).
///
/// One row covers one crop from one harvested planting. A sale that draws on
/// two harvests of the same crop is two rows sharing a [saleGroupId], so every
/// kilogram still traces back to its Planting ID.
class BagsakanSale extends Equatable {
  const BagsakanSale({
    required this.id,
    required this.saleGroupId,
    required this.farmerId,
    required this.bagsakanId,
    required this.declarationId,
    required this.cropId,
    required this.quantityKg,
    required this.soldOn,
    this.recordedBy,
    this.createdAt,
  });

  final String id;

  /// Shared by every row recorded in one submission of a bagsakan's form.
  final String saleGroupId;
  final String farmerId;
  final String bagsakanId;

  /// The harvested planting the kilograms came from.
  final String declarationId;
  final String cropId;
  final double quantityKg;
  final DateTime soldOn;

  /// Technician or MAO who recorded the sale for the farmer; null when the
  /// farmer recorded it.
  final String? recordedBy;
  final DateTime? createdAt;

  factory BagsakanSale.fromMap(Map<String, dynamic> map) => BagsakanSale(
    id: asString(map['id']),
    saleGroupId: asString(map['sale_group_id']),
    farmerId: asString(map['farmer_id']),
    bagsakanId: asString(map['bagsakan_id']),
    declarationId: asString(map['declaration_id']),
    cropId: asString(map['crop_id']),
    quantityKg: asDouble(map['quantity_kg']),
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
    soldOn,
    recordedBy,
  ];
}
