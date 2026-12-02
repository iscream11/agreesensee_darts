import 'package:equatable/equatable.dart';

import '../core/constants/app_constants.dart';
import '../core/utils/parsing.dart';

/// A trading post / drop-off hub ("Bagsakan") where farmers deliver produce
/// (Supabase `bagsakans` table).
///
/// Only Technicians and MAO administrators can register a [Bagsakan] based on
/// farmer interviews (e.g., where the farmer delivered during their last
/// harvest). Centralizing bagsakan creation under field technicians prevents
/// duplicate or misspelled free-text market names, enabling accurate
/// per-bagsakan supply-versus-demand tracking.
class Bagsakan extends Equatable {
  const Bagsakan({
    required this.id,
    required this.name,
    required this.barangay,
    this.contactPerson,
    this.contactNumber,
    this.capacityTons = 0,
    this.cropDemandTons = const {},
    this.createdBy,
    this.notes,
    this.createdAt,
  });

  final String id;
  final String name;

  /// Barangay or municipality where the trading post operates.
  final String barangay;
  final String? contactPerson;
  final String? contactNumber;

  /// Overall 90-day absorption capacity (metric tons): the sum of the per-crop
  /// demand a technician recorded. 0 means nothing was recorded — no default
  /// capacity is assumed.
  final double capacityTons;

  /// Per-crop 90-day demand (metric tons), keyed by `cropId`, exactly as a
  /// technician recorded it. A crop that is not listed has **no recorded
  /// demand** at this bagsakan — it is not estimated from [capacityTons].
  final Map<String, double> cropDemandTons;

  /// Profile ID of the Technician or MAO who registered this bagsakan.
  final String? createdBy;
  final String? notes;
  final DateTime? createdAt;

  factory Bagsakan.fromMap(Map<String, dynamic> map) {
    final rawMap = map['crop_demand_tons'];
    final parsedDemand = <String, double>{};
    if (rawMap is Map) {
      for (final entry in rawMap.entries) {
        final val = asDouble(entry.value);
        if (val > 0) {
          parsedDemand[entry.key.toString()] = val;
        }
      }
    }
    return Bagsakan(
      id: asString(map['id']),
      name: asString(map['name'], 'Bagsakan'),
      barangay: asString(map['barangay']),
      contactPerson: asStringOrNull(map['contact_person']),
      contactNumber: asStringOrNull(map['contact_number']),
      capacityTons: asDouble(map['capacity_tons']),
      cropDemandTons: parsedDemand,
      createdBy: asStringOrNull(map['created_by']),
      notes: asStringOrNull(map['notes']),
      createdAt: asDate(map['created_at']),
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'barangay': barangay,
        'contact_person': contactPerson,
        'contact_number': contactNumber,
        'capacity_tons': capacityTons,
        'crop_demand_tons': cropDemandTons,
        'created_by': createdBy,
        'notes': notes,
        'created_at': dateToWire(createdAt),
      };

  Bagsakan copyWith({
    String? name,
    String? barangay,
    String? contactPerson,
    String? contactNumber,
    double? capacityTons,
    Map<String, double>? cropDemandTons,
    String? createdBy,
    String? notes,
  }) =>
      Bagsakan(
        id: id,
        name: name ?? this.name,
        barangay: barangay ?? this.barangay,
        contactPerson: contactPerson ?? this.contactPerson,
        contactNumber: contactNumber ?? this.contactNumber,
        capacityTons: capacityTons ?? this.capacityTons,
        cropDemandTons: cropDemandTons ?? this.cropDemandTons,
        createdBy: createdBy ?? this.createdBy,
        notes: notes ?? this.notes,
        createdAt: createdAt,
      );

  /// True when a technician recorded this bagsakan's demand for [cropId].
  bool hasRecordedDemandFor(String cropId) =>
      (cropDemandTons[cropId] ?? 0) > 0;

  /// Recorded 90-day demand (tons) for [cropId] at this bagsakan, or 0 when
  /// none was recorded. Callers must treat 0 as "not recorded", not as "no
  /// buyers": a missing figure is never filled in with an estimate.
  double demandForCropTons(String cropId) {
    final recorded = cropDemandTons[cropId];
    return (recorded != null && recorded > 0) ? recorded : 0;
  }

  /// Crops in the catalog with no recorded demand at this bagsakan.
  List<String> get cropsWithoutRecordedDemand => [
        for (final c in CropCatalog.crops)
          if (!hasRecordedDemandFor(c.id)) c.id,
      ];

  @override
  List<Object?> get props => [
        id,
        name,
        barangay,
        contactPerson,
        contactNumber,
        capacityTons,
        cropDemandTons,
        createdBy,
        notes,
      ];
}
