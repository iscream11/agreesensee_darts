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
    this.capacityTons = 50,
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

  /// Overall 90-day cropping-cycle absorption capacity (metric tons).
  final double capacityTons;

  /// Per-crop 90-day demand (metric tons), keyed by `cropId`.
  /// When a crop is not explicitly listed in [cropDemandTons], its share is
  /// estimated proportionally from [capacityTons] and the catalog demand mix.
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
      capacityTons: asDouble(map['capacity_tons'], 50),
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

  /// Resolved 90-day demand (tons) for [cropId] at this bagsakan.
  double demandForCropTons(String cropId) {
    final explicit = cropDemandTons[cropId];
    if (explicit != null && explicit > 0) return explicit;
    final totalCatalog = CropCatalog.crops
        .fold<double>(0, (sum, c) => sum + c.projectedDemandTons);
    final cropCatalog = CropCatalog.byIdOrFirst(cropId).projectedDemandTons;
    if (totalCatalog <= 0) return capacityTons / CropCatalog.crops.length;
    return capacityTons * (cropCatalog / totalCatalog);
  }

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
