import 'package:equatable/equatable.dart';

import '../core/constants/app_constants.dart';
import '../core/utils/parsing.dart';
import 'enums.dart';

/// A crop declaration — a farmer's record of what they are planting, where, and
/// when (Supabase `crop_declarations` table).
///
/// It is a **record, not an application**: it saves as [DeclarationStatus.active]
/// immediately, with no approval queue. AgriSense advises before planting (see
/// the risk verdict captured in [riskAtDeclaration]) and records afterwards.
///
/// [expectedYieldKg] and [projectedPricePerKg] are **system-derived**, not
/// farmer-entered — computed from the calibrated dataset and the barangay's
/// suitability index at save time. A farmer cannot know these numbers, so the
/// app no longer asks them to guess.
class CropDeclaration extends Equatable {
  const CropDeclaration({
    required this.id,
    required this.farmerId,
    required this.farmId,
    required this.cropId,
    required this.variety,
    required this.areaHa,
    required this.plantingDate,
    required this.expectedHarvestDate,
    required this.expectedYieldKg,
    required this.barangay,
    required this.status,
    this.seedlingSowingDate,
    this.companionCropIds = const [],
    this.projectedPricePerKg,
    this.riskAtDeclaration,
    this.bagsakanId,
    this.recordedBy,
    this.notes,
    this.createdAt,
    this.updatedAt,
    this.plantingId,
    this.cycleNumber,
  });

  final String id;

  /// `PLT-YYYY-NNNNNN` — the public identifier of this one planting, issued by
  /// the database when the row is first saved (migration 008) and never changed
  /// afterwards. Distinct from [cropId], which only names the crop: a farmer
  /// who plants okra three times has one crop ID and three Planting IDs.
  ///
  /// Null until the server has saved the row: in demo mode, after an offline
  /// save, or on a database without migration 008. The app never makes one up.
  final String? plantingId;

  /// How many times this farmer has planted [cropId] on [farmId], this planting
  /// included (1, 2, 3 …). Issued by the database alongside [plantingId]; not
  /// reset by a new year. Null in the same cases as [plantingId].
  final int? cycleNumber;
  final String farmerId;
  final String farmId;
  final String cropId;
  final String variety;
  final double areaHa;

  /// Transplanting date for nursery-raised crops, or the direct-sowing date.
  /// This is day 0 of the crop calendar.
  final DateTime plantingDate;

  /// When seed went into the seedbed, for crops raised from seedlings. Null for
  /// direct-seeded crops. Precedes [plantingDate] by the crop's nursery period.
  final DateTime? seedlingSowingDate;

  final DateTime expectedHarvestDate;

  /// System-derived expected yield (kg) — calibrated mean yield × area ×
  /// barangay suitability index.
  final double expectedYieldKg;

  final String barangay;
  final DeclarationStatus status;

  /// Intercropping (mix-and-match) companion crops planted with the main crop.
  final List<String> companionCropIds;

  /// System-derived baseline farmgate price (₱/kg) at declaration time.
  final double? projectedPricePerKg;

  /// The oversupply/suitability verdict the app showed *before* the farmer
  /// committed — `low` / `caution` / `high`. Retained so the study can report
  /// whether farmers acted on the advice they were given.
  final String? riskAtDeclaration;

  /// Expected Bagsakan (trading post) where this harvest will be delivered.
  /// Automatically pre-filled from the farmer's previous harvest drop-off.
  final String? bagsakanId;

  /// Profile ID of the Technician / MAO who encoded this declaration on behalf
  /// of the farmer (null when self-declared by the farmer).
  final String? recordedBy;

  final String? notes;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  factory CropDeclaration.fromMap(Map<String, dynamic> map) => CropDeclaration(
        id: asString(map['id']),
        farmerId: asString(map['farmer_id']),
        farmId: asString(map['farm_id']),
        cropId: asString(map['crop_id']),
        variety: asString(map['variety']),
        areaHa: asDouble(map['area_ha']),
        plantingDate: asDateOr(map['planting_date'], DateTime.now()),
        seedlingSowingDate: asDate(map['seedling_sowing_date']),
        expectedHarvestDate:
            asDateOr(map['expected_harvest_date'], DateTime.now()),
        expectedYieldKg: asDouble(map['expected_yield_kg']),
        barangay: asString(map['barangay']),
        status: DeclarationStatus.fromWire(asStringOrNull(map['status'])),
        companionCropIds: asStringList(map['companion_crop_ids']),
        projectedPricePerKg: asDoubleOrNull(map['projected_price_per_kg']),
        riskAtDeclaration: asStringOrNull(map['risk_at_declaration']),
        bagsakanId: asStringOrNull(map['bagsakan_id']),
        recordedBy: asStringOrNull(map['recorded_by']),
        notes: asStringOrNull(map['notes']),
        createdAt: asDate(map['created_at']),
        updatedAt: asDate(map['updated_at']),
        plantingId: asStringOrNull(map['planting_id']),
        cycleNumber: asIntOrNull(map['cycle_number']),
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'farmer_id': farmerId,
        'farm_id': farmId,
        'crop_id': cropId,
        'variety': variety,
        'area_ha': areaHa,
        'planting_date': dateOnlyToWire(plantingDate),
        'seedling_sowing_date': dateOnlyToWire(seedlingSowingDate),
        'expected_harvest_date': dateOnlyToWire(expectedHarvestDate),
        'expected_yield_kg': expectedYieldKg,
        'barangay': barangay,
        'status': status.wire,
        'companion_crop_ids': companionCropIds,
        'projected_price_per_kg': projectedPricePerKg,
        'risk_at_declaration': riskAtDeclaration,
        'bagsakan_id': ?bagsakanId,
        'recorded_by': ?recordedBy,
        'notes': notes,
        'created_at': dateToWire(createdAt),
        'updated_at': dateToWire(updatedAt),
        // Issued by the database. Kept here so the offline cache remembers
        // them; left out while unknown, so a new planting never sends one, and
        // the database ignores any value it is sent.
        'planting_id': ?plantingId,
        'cycle_number': ?cycleNumber,
      };

  CropDeclaration copyWith({
    String? cropId,
    String? variety,
    double? areaHa,
    DateTime? plantingDate,
    DateTime? seedlingSowingDate,
    DateTime? expectedHarvestDate,
    double? expectedYieldKg,
    String? barangay,
    DeclarationStatus? status,
    List<String>? companionCropIds,
    double? projectedPricePerKg,
    String? riskAtDeclaration,
    String? bagsakanId,
    String? recordedBy,
    String? notes,
    DateTime? updatedAt,
  }) =>
      CropDeclaration(
        id: id,
        farmerId: farmerId,
        farmId: farmId,
        cropId: cropId ?? this.cropId,
        variety: variety ?? this.variety,
        areaHa: areaHa ?? this.areaHa,
        plantingDate: plantingDate ?? this.plantingDate,
        seedlingSowingDate: seedlingSowingDate ?? this.seedlingSowingDate,
        expectedHarvestDate: expectedHarvestDate ?? this.expectedHarvestDate,
        expectedYieldKg: expectedYieldKg ?? this.expectedYieldKg,
        barangay: barangay ?? this.barangay,
        status: status ?? this.status,
        companionCropIds: companionCropIds ?? this.companionCropIds,
        projectedPricePerKg: projectedPricePerKg ?? this.projectedPricePerKg,
        riskAtDeclaration: riskAtDeclaration ?? this.riskAtDeclaration,
        bagsakanId: bagsakanId ?? this.bagsakanId,
        recordedBy: recordedBy ?? this.recordedBy,
        notes: notes ?? this.notes,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        plantingId: plantingId,
        cycleNumber: cycleNumber,
      );

  String get cropName => CropCatalog.nameFor(cropId);

  /// Expected yield expressed in metric tons (for supply aggregation).
  double get expectedYieldTons => expectedYieldKg / 1000.0;

  /// Expected yield × the price recorded at declaration. Null when this row
  /// has no projected price on record — no catalog price is put in its place.
  double? get projectedRevenue => projectedPricePerKg == null
      ? null
      : expectedYieldKg * projectedPricePerKg!;

  /// Day 0 of the crop calendar — the seedbed date when the crop is raised from
  /// seedlings, otherwise the direct-sowing date.
  DateTime get cycleStartDate => seedlingSowingDate ?? plantingDate;

  bool get raisedFromSeedlings => seedlingSowingDate != null;

  /// Still marked growing although its expected harvest date has passed: the
  /// harvest was never recorded, or the crop never made it. Until the farmer
  /// says which, the planting is neither upcoming supply nor a finished one.
  bool isHarvestOverdue([DateTime? now]) {
    if (status != DeclarationStatus.active) return false;
    final n = now ?? DateTime.now();
    final today = DateTime(n.year, n.month, n.day);
    final due = DateTime(expectedHarvestDate.year, expectedHarvestDate.month,
        expectedHarvestDate.day);
    return due.isBefore(today);
  }

  @override
  List<Object?> get props => [
        id,
        farmerId,
        farmId,
        cropId,
        variety,
        areaHa,
        plantingDate,
        seedlingSowingDate,
        expectedHarvestDate,
        expectedYieldKg,
        status,
        companionCropIds,
        bagsakanId,
        recordedBy,
        plantingId,
        cycleNumber,
      ];
}
