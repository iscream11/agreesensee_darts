import '../core/cache/local_cache.dart';
import '../core/constants/app_constants.dart';
import '../core/utils/provisional_reference.dart';
import '../models/bagsakan.dart';
import '../models/bagsakan_sale.dart';
import '../models/calamity_report.dart';
import '../models/cooperative.dart';
import '../models/crop_declaration.dart';
import '../models/enums.dart';
import '../models/expense.dart';
import '../models/barangay_assignment.dart';
import '../models/demand_signal.dart';
import '../models/farm.dart';
import '../models/logbook_entry.dart';
import '../models/planned_activity.dart';
import '../models/production_report.dart';
import '../models/profile.dart';

/// Seeds the local cache with fictional sample data the first time the app
/// runs in demo mode. None of it is a real person, farm, trading post or
/// market figure; it is shaped so every screen and engine has something true
/// to its own rules to show:
///
/// * **Smallholder volumes.** Every planting is a vegetable plot of 200–1,200
///   m² on a 0.6–1.8 ha farm, and its expected yield is plot area × the crop
///   dataset's mean yield per hectare (the same figure the declaration form
///   uses), so no farmer expects a tonne of one crop in one cycle
///   (see [AppConstants.singleFarmerCycleReviewKg]); harvests on record are
///   the same plots' previous cycle.
/// * **One oversupply, where it really happens.** Ten ampalaya growers
///   deliver to the Tubungan Municipal Bagsakan and harvest within five weeks
///   of each other: 6.48 t against the 4.5 t it takes in 90 days → **High**.
///   Eggplant there is near balance; every other crop has room. The bagsakan
///   demand figures are demo values for small trading posts, not surveyed.
/// * Municipality-wide the association's supply is a small share of the
///   municipal demand baseline, so the municipal index reads Low for every
///   crop — 49 smallholders cannot glut a municipality, only a trading post.
///   Harvest-week congestion is counted in farmers, so it still shows.
/// * Juan Dela Cruz (the primary demo farmer) has declarations, expenses, a
///   logbook history, and a calamity report so every farmer screen is populated.
///
/// Demo sign-in accounts (any password works in demo mode):
///   • farmer@agrisense.ph      — Juan Dela Cruz (Farmer)
///   • technician@agrisense.ph  — Rosario Beltran (Technician)
///   • coop@agrisense.ph        — Maria Santos (Cooperative)
class DemoSeed {
  const DemoSeed._();

  /// Bumped whenever the seeded records change, so a device holding the old
  /// demo data is reseeded instead of mixing the two.
  static const String seededFlag = 'demo_seeded_v11';
  static const String coopId = 'coop-tubungan-vegetable';
  static const String juanId = 'demo-farmer-juan';
  static const String mariaId = 'demo-coop-maria';
  static const String juanFarmId = 'farm-juan-igpaho';
  static const String technicianId = 'demo-tech-rosario';
  static const String maoId = 'demo-mao-roberto';

  static const String bagsakanTubunganId = 'bagsakan-tubungan';
  static const String bagsakanGuimbalId = 'bagsakan-guimbal';
  static const String bagsakanSuperId = 'bagsakan-super';

  static Future<void> ensureSeeded(LocalCache cache) async {
    if (cache.has(seededFlag)) return;

    final now = DateTime.now();
    DateTime daysFromNow(int d) => DateTime(now.year, now.month, now.day + d);
    DateTime daysAgo(int d) => DateTime(now.year, now.month, now.day - d);

    // ── Cooperative ────────────────────────────────────────────────────────
    // Its member_count is written once the member accounts below exist, from
    // those accounts — so the demo's stored count agrees with its records.
    Cooperative cooperativeWithMembers(int memberCount) => Cooperative(
          id: coopId,
          name: 'Tubungan Vegetable Growers Association',
          barangay: 'Zone I (Poblacion)',
          contactPerson: 'Maria Santos',
          contactNumber: '0917 555 0142',
          memberCount: memberCount,
          buyBackCapacityTons: 120,
          createdAt: daysAgo(400),
        );

    // ── Bagsakans (registered by Technicians from farmer interviews) ────────
    // Demand is what each post takes per 90 days (demo values). The two local
    // posts are small: Tubungan's 4.5 t of ampalaya is ~170 kg per market day
    // over its two market days a week.
    final bagsakans = <Bagsakan>[
      Bagsakan(
        id: bagsakanTubunganId,
        name: 'Tubungan Municipal Bagsakan',
        barangay: 'Zone I (Poblacion)',
        contactPerson: 'Nester T. Tabalina',
        contactNumber: '0917 555 0210',
        capacityTons: 24,
        cropDemandTons: const {
          'ampalaya': 4.5,
          'eggplant': 4.8,
          'okra': 3,
          'string_beans': 2.5,
          'tomato': 3.5,
          'squash': 3,
          'corn': 1.5,
          'pechay': 1.2,
        },
        createdBy: technicianId,
        notes: 'Primary municipal bagsakan operating Tuesday and Friday market days.',
        createdAt: daysAgo(300),
      ),
      Bagsakan(
        id: bagsakanGuimbalId,
        name: 'Guimbal Coastal Trading Post',
        barangay: 'Zone I (Poblacion)',
        contactPerson: 'Ramoncito Garin',
        contactNumber: '0918 555 0344',
        capacityTons: 28,
        cropDemandTons: const {
          'ampalaya': 5,
          'eggplant': 6,
          'okra': 3,
          'string_beans': 3,
          'tomato': 4,
          'squash': 3.5,
          'corn': 2,
          'pechay': 1.5,
        },
        createdBy: technicianId,
        notes: 'Regional consolidator hub serving southern Iloilo coastal towns.',
        createdAt: daysAgo(250),
      ),
      Bagsakan(
        id: bagsakanSuperId,
        name: 'Iloilo Terminal Market (Super) Bagsakan',
        barangay: 'Zone I (Poblacion)',
        contactPerson: 'Consolidators Desk',
        contactNumber: '0919 555 0899',
        capacityTons: 140,
        cropDemandTons: const {
          'ampalaya': 18,
          'eggplant': 24,
          'okra': 16,
          'string_beans': 15,
          'tomato': 22,
          'squash': 20,
          'corn': 15,
          'pechay': 10,
        },
        createdBy: technicianId,
        notes: 'Main provincial wholesale terminal where upland vegetable bulk deliveries land.',
        createdAt: daysAgo(240),
      ),
    ];

    // ── Profiles ───────────────────────────────────────────────────────────
    final profiles = <Profile>[
      Profile(
        id: juanId,
        firstName: 'Juan',
        middleName: 'Ramos',
        lastName: 'Dela Cruz',
        username: 'juan.delacruz',
        role: UserRole.farmer,
        email: 'farmer@agrisense.ph',
        contactNumber: '0918 222 1010',
        barangay: 'Igpaho',
        cooperativeId: coopId,
        rsbsaNumber: '99-99-99-002-000123', // synthetic test range
        verification: AccountVerification.verified,
        verifiedBy: technicianId,
        verifiedAt: daysAgo(118),
        defaultBagsakanId: bagsakanTubunganId,
        createdAt: daysAgo(120),
      ),
      Profile(
        id: technicianId,
        firstName: 'Rosario',
        lastName: 'Beltran',
        username: 'rosario.beltran',
        role: UserRole.technician,
        email: 'technician@agrisense.ph',
        contactNumber: '0929 471 8830',
        barangay: 'Igpaho',
        verification: AccountVerification.verified,
        verifiedAt: daysAgo(199),
        createdAt: daysAgo(200),
      ),
      Profile(
        id: maoId,
        firstName: 'Roberto',
        lastName: 'Aquino',
        username: 'roberto.aquino',
        role: UserRole.mao,
        email: 'mao@agrisense.ph',
        contactNumber: '0917 555 0001',
        barangay: 'Zone I (Poblacion)',
        verification: AccountVerification.verified,
        verifiedAt: daysAgo(399),
        createdAt: daysAgo(400),
      ),
      Profile(
        id: mariaId,
        firstName: 'Maria',
        lastName: 'Santos',
        username: 'maria.santos',
        role: UserRole.cooperative,
        email: 'coop@agrisense.ph',
        contactNumber: '0917 555 0142',
        barangay: 'Zone I (Poblacion)',
        cooperativeId: coopId,
        verification: AccountVerification.verified,
        verifiedAt: daysAgo(399),
        createdAt: daysAgo(400),
      ),
    ];

    // ── Farm (Juan) ────────────────────────────────────────────────────────
    final farms = <Farm>[
      Farm(
        id: juanFarmId,
        ownerId: juanId,
        barangay: 'Igpaho',
        totalAreaHa: 1.5,
        latitude: 10.7896,
        longitude: 122.3186,
        soilType: 'Clay loam',
        previousCrops: const ['ampalaya', 'eggplant'],
        previousActivities: 'Rice paddy (wet season), vegetables (dry season).',
        createdAt: daysAgo(120),
      ),
    ];

    // ── Crop declarations ──────────────────────────────────────────────────
    // Sized to smallholder vegetable growers: each planting is a plot of
    // 200–1,200 m², and expected yield = plot area × the crop dataset's mean
    // yield per hectare — 300–900 kg per farmer per crop per cycle, never a
    // tonne. Ampalaya is the cash crop and is over-planted — 18 growers whose
    // harvests cluster into a five-week band — and ten of them (with Juan)
    // deliver to the Tubungan Municipal Bagsakan, which reads High; eggplant
    // there is near balance; every other bagsakan and crop has room.
    final declarations = <CropDeclaration>[];

    /// Expected yield of [areaHa] of [cropId], in whole kilograms.
    double expectedKg(String cropId, double areaHa) =>
        (areaHa * CropCatalog.byIdOrFirst(cropId).baselineYieldPerHa)
            .roundToDouble();

    // Juan's own declarations: 700 m² of ampalaya and 400 m² of eggplant on
    // his 1.5 ha farm (rice in the wet season, vegetables in the dry).
    declarations.add(CropDeclaration(
      id: 'decl-juan-ampalaya',
      farmerId: juanId,
      farmId: juanFarmId,
      cropId: 'ampalaya',
      variety: 'Lowland',
      areaHa: 0.07,
      plantingDate: daysAgo(40),
      expectedHarvestDate: daysFromNow(30),
      expectedYieldKg: expectedKg('ampalaya', 0.07),
      barangay: 'Igpaho',
      status: DeclarationStatus.active,
      projectedPricePerKg: 45,
      riskAtDeclaration: 'caution',
      bagsakanId: bagsakanTubunganId,
      notes: 'First declaration of the dry season.',
      createdAt: daysAgo(45),
    ));
    declarations.add(CropDeclaration(
      id: 'decl-juan-eggplant',
      farmerId: juanId,
      farmId: juanFarmId,
      cropId: 'eggplant',
      variety: 'Lowland',
      areaHa: 0.04,
      seedlingSowingDate: daysAgo(38),
      plantingDate: daysAgo(10),
      expectedHarvestDate: daysFromNow(70),
      expectedYieldKg: expectedKg('eggplant', 0.04),
      barangay: 'Igpaho',
      status: DeclarationStatus.active,
      projectedPricePerKg: 40,
      riskAtDeclaration: 'low',
      bagsakanId: bagsakanTubunganId,
      createdAt: daysAgo(10),
    ));

    // Last season's okra, already harvested and sold — without this the Harvest
    // tab, the realised P&L, and the sold-to capture are all dead screens.
    declarations.add(CropDeclaration(
      id: 'decl-juan-okra',
      farmerId: juanId,
      farmId: juanFarmId,
      cropId: 'okra',
      variety: 'Lowland',
      areaHa: 0.08,
      plantingDate: daysAgo(145),
      expectedHarvestDate: daysAgo(90),
      expectedYieldKg: expectedKg('okra', 0.08),
      barangay: 'Igpaho',
      status: DeclarationStatus.harvested,
      projectedPricePerKg: 35,
      bagsakanId: bagsakanTubunganId,
      notes: 'Last season project.',
      createdAt: daysAgo(150),
    ));

    // The municipal background: 48 association members across eight crops.
    const barangays = <String>[
      'Igpaho', 'Badiang', 'Bagunanay', 'Bondoc', 'Buenavista', 'Cadabdab',
      'Igdampog Sur', 'Igtuble', 'Molina', 'Morcillas', 'Tabat', 'Talento',
    ];
    const firstNames = <String>[
      'Jose', 'Antonio', 'Rosa', 'Pedro', 'Ana', 'Mario', 'Linda', 'Carlos',
      'Elena', 'Ramon', 'Teresa', 'Andres', 'Carmen', 'Felipe', 'Lucia', 'Nilo',
    ];
    const lastNames = <String>[
      'Reyes', 'Bautista', 'Garcia', 'Ramos', 'Mendoza', 'Flores',
      'Villanueva', 'Castro', 'Gabon', 'Donado', 'Salcedo', 'Tabalina',
    ];
    const bagsakanIds = <String>[
      bagsakanTubunganId,
      bagsakanTubunganId,
      bagsakanGuimbalId,
      bagsakanSuperId,
    ];
    // (crop, growers, plot sizes in ha cycled across its growers, first
    // harvest day, harvest spread in days). Plot sizes keep every planting
    // under a tonne at the dataset's mean yield: 0.07 ha of ampalaya is
    // 840 kg, 0.05 ha of eggplant 900 kg, 0.12 ha of sweet corn 720 kg.
    const mix = <(String, int, List<double>, int, int)>[
      ('ampalaya', 18, [0.05, 0.07, 0.04, 0.06, 0.03, 0.07, 0.05], 20, 35),
      ('eggplant', 13, [0.03, 0.05, 0.02, 0.04, 0.03], 25, 55),
      ('okra', 5, [0.06, 0.09, 0.05, 0.08, 0.07], 30, 70),
      ('string_beans', 4, [0.08, 0.10, 0.06, 0.09], 35, 75),
      ('tomato', 3, [0.03, 0.04, 0.02], 40, 80),
      ('squash', 3, [0.04, 0.05, 0.06], 45, 85),
      ('corn', 1, [0.12], 60, 1),
      ('pechay', 1, [0.06], 22, 1),
    ];

    // Each member's current plot, kept so last cycle's harvest (below) can
    // be the same plot, the same crop, and the same bagsakan.
    final plots = <int, ({String cropId, double areaHa, DateTime planted,
        String bagsakanId, String barangay})>{};

    var member = 0;
    var membersWithoutRsbsa = 0;
    for (final (cropId, growers, plotSizes, firstHarvest, spread) in mix) {
      final crop = CropCatalog.byIdOrFirst(cropId);
      for (var n = 0; n < growers; n++) {
        member++;
        final areaHa = plotSizes[n % plotSizes.length];
        final harvest = daysFromNow(firstHarvest + (member % spread));
        final brgy = barangays[member % barangays.length];
        final targetBagsakan = bagsakanIds[member % bagsakanIds.length];
        final farmerId = 'bg-farmer-$member';
        final farmId = 'bg-farm-$member';

        // Every member who has a declaration also has an account and a farm:
        // a planting that points at a farmer or farm that does not exist is
        // exactly what the MAO record checks flag, so the demo must not
        // contain any. (16 first × 12 last names gives 48 distinct names.)
        //
        // Verification is varied so the portals show every state: most were
        // verified by the technician, some gave an RSBSA number nobody has
        // checked yet (pending), and some gave none (unverified, with the
        // provisional reference a registration without a number gets).
        final fn = firstNames[member % firstNames.length];
        final ln = lastNames[member % lastNames.length];
        final hasRsbsa = member % 12 != 5;
        final status = !hasRsbsa
            ? AccountVerification.unverified
            : member % 8 == 0
                ? AccountVerification.pending
                : AccountVerification.verified;
        profiles.add(Profile(
          id: farmerId,
          firstName: fn,
          lastName: ln,
          username: '${fn.toLowerCase()}.${ln.toLowerCase()}.$member',
          role: UserRole.farmer,
          email: 'farmer$member@agrisense.ph',
          contactNumber: '0900 000 ${(2000 + member).toString()}',
          barangay: brgy,
          cooperativeId: coopId,
          // Synthetic range (99-99-99-…), never a real RSBSA number.
          rsbsaNumber: hasRsbsa
              ? '99-99-99-002-${(200000 + member).toString()}'
              : null,
          provisionalReference: hasRsbsa
              ? null
              : ProvisionalReference.format(++membersWithoutRsbsa),
          verification: status,
          verifiedBy:
              status == AccountVerification.verified ? technicianId : null,
          verifiedAt:
              status == AccountVerification.verified ? daysAgo(90) : null,
          defaultBagsakanId: targetBagsakan,
          createdAt: daysAgo(95),
        ));
        // The whole farm (rice and other uses included) is 0.6–1.8 ha; the
        // vegetable plot is a small part of it.
        farms.add(Farm(
          id: farmId,
          ownerId: farmerId,
          barangay: brgy,
          totalAreaHa:
              double.parse((0.6 + (member % 9) * 0.15).toStringAsFixed(2)),
          soilType: const ['Clay loam', 'Loam', 'Sandy loam'][member % 3],
          previousCrops: [cropId],
          createdAt: daysAgo(95),
        ));

        final planted =
            harvest.subtract(Duration(days: crop.growthDurationDays));
        plots[member] = (
          cropId: cropId,
          areaHa: areaHa,
          planted: planted,
          bagsakanId: targetBagsakan,
          barangay: brgy,
        );
        declarations.add(CropDeclaration(
          id: 'decl-bg-$member',
          farmerId: farmerId,
          farmId: farmId,
          cropId: cropId,
          variety: crop.name,
          areaHa: areaHa,
          plantingDate: planted,
          expectedHarvestDate: harvest,
          expectedYieldKg: expectedKg(cropId, areaHa),
          barangay: brgy,
          status: DeclarationStatus.active,
          projectedPricePerKg: crop.baselinePricePerKg,
          bagsakanId: targetBagsakan,
          recordedBy: member <= 6 ? technicianId : null,
          createdAt: daysAgo(40),
        ));
      }
    }

    // ── Expenses (Juan's Ampalaya project) ────────────────────────────────
    // Sized to his 700 m² plot: ₱2,660 forty days into a 70-day crop, against
    // the dataset's ~₱8,200 full-season cost for 0.07 ha of ampalaya.
    final expenses = <Expense>[
      Expense(
        id: 'exp-1',
        declarationId: 'decl-juan-ampalaya',
        farmerId: juanId,
        category: ExpenseCategory.seed,
        description: 'Galaxy F1 ampalaya seeds (25 g pack)',
        amount: 380,
        incurredOn: daysAgo(44),
      ),
      Expense(
        id: 'exp-2',
        declarationId: 'decl-juan-ampalaya',
        farmerId: juanId,
        category: ExpenseCategory.fertilizer,
        description: 'Basal fertilizer application',
        amount: 520,
        incurredOn: daysAgo(38),
        // Captured while logging the activity, not as a separate entry.
        logbookEntryId: 'log-3',
      ),
      Expense(
        id: 'exp-3',
        declarationId: 'decl-juan-ampalaya',
        farmerId: juanId,
        category: ExpenseCategory.labor,
        description: 'Land prep & trellising (2 man-days)',
        amount: 900,
        incurredOn: daysAgo(38),
      ),
      Expense(
        id: 'exp-4',
        declarationId: 'decl-juan-ampalaya',
        farmerId: juanId,
        category: ExpenseCategory.irrigation,
        description: 'Pump fuel',
        amount: 300,
        incurredOn: daysAgo(20),
      ),
      Expense(
        id: 'exp-5',
        declarationId: 'decl-juan-ampalaya',
        farmerId: juanId,
        category: ExpenseCategory.pesticide,
        description: 'Foliar spray vs. fruit fly',
        amount: 560,
        incurredOn: daysAgo(12),
        logbookEntryId: 'log-4',
      ),
    ];

    // ── Logbook (Juan) ────────────────────────────────────────────────────
    final logs = <LogbookEntry>[
      LogbookEntry(
        id: 'log-1',
        farmerId: juanId,
        declarationId: 'decl-juan-ampalaya',
        activity: ActivityType.landPrep,
        title: 'Plowing and bed preparation',
        performedOn: daysAgo(44),
        details: 'Two passes, raised beds at 1m spacing.',
        plannedActivityId: 'plan-1',
      ),
      LogbookEntry(
        id: 'log-2',
        farmerId: juanId,
        declarationId: 'decl-juan-ampalaya',
        activity: ActivityType.planting,
        title: 'Direct seeding of ampalaya',
        performedOn: daysAgo(40),
        inputUsed: 'Galaxy F1',
        quantity: 25,
        unit: 'g',
      ),
      LogbookEntry(
        id: 'log-3',
        farmerId: juanId,
        declarationId: 'decl-juan-ampalaya',
        activity: ActivityType.fertilizing,
        title: 'Basal fertilizer application',
        performedOn: daysAgo(38),
        inputUsed: 'Complete 14-14-14',
        quantity: 15,
        unit: 'kg',
        cost: 520,
        expenseId: 'exp-2',
        plannedActivityId: 'plan-2',
      ),
      LogbookEntry(
        id: 'log-4',
        farmerId: juanId,
        declarationId: 'decl-juan-ampalaya',
        activity: ActivityType.pestControl,
        title: 'Foliar spray vs. fruit fly',
        performedOn: daysAgo(12),
        inputUsed: 'Cypermethrin',
        quantity: 0.25,
        unit: 'L',
        cost: 560,
        expenseId: 'exp-5',
      ),
    ];

    // ── Calamity report (Juan) ────────────────────────────────────────────
    final calamities = <CalamityReport>[
      CalamityReport(
        id: 'cal-1',
        farmerId: juanId,
        barangay: 'Igpaho',
        type: CalamityType.typhoon,
        occurredOn: daysAgo(8),
        // 300 m² of the 700 m² plot; 35% of its expected 360 kg at ₱45/kg.
        affectedAreaHa: 0.03,
        lossPercent: 35,
        status: VerificationStatus.underReview,
        declarationId: 'decl-juan-ampalaya',
        cropId: 'ampalaya',
        estimatedLossValue: 5670,
        description:
            'Strong winds from TS "Crising" lodged trellises on the lower plot.',
      ),
    ];

    // ── Market channels (cooperative buy-back) ────────────────────────────
    final channels = <MarketChannel>[
      MarketChannel(
        id: 'chan-1',
        cooperativeId: coopId,
        name: 'Association Surplus Buy-back',
        type: 'buy_back',
        capacityTons: 60,
        cropIds: const ['ampalaya', 'eggplant', 'okra'],
        pricePerKg: 38,
        contact: '0917 555 0142',
        notes: 'Guaranteed floor price for member surplus.',
      ),
      MarketChannel(
        id: 'chan-2',
        cooperativeId: coopId,
        name: 'Iloilo City Terminal Market',
        type: 'neighboring_market',
        capacityTons: 200,
        cropIds: const ['ampalaya', 'tomato', 'squash'],
        pricePerKg: 42,
        contact: 'La Paz Public Market consolidators',
      ),
      MarketChannel(
        id: 'chan-3',
        cooperativeId: coopId,
        name: 'AgriProcess Pickling Plant',
        type: 'processor',
        capacityTons: 80,
        cropIds: const ['ampalaya', 'squash'],
        pricePerKg: 30,
        contact: 'procurement@agriprocess.ph',
        notes: 'Absorbs Grade-B produce for pickling.',
      ),
    ];

    // ── Crop calendar ──────────────────────────────────────────────────────
    // A slice of a real protocol against Juan's ampalaya planting: some work
    // already done, one item overdue, the rest ahead — so the calendar, the
    // "needs doing now" card, and the cost-capture flow all have something to
    // show on first launch.
    final planned = <PlannedActivity>[
      PlannedActivity(
        id: 'plan-1',
        declarationId: 'decl-juan-ampalaya',
        farmerId: juanId,
        activity: ActivityType.landPrep,
        title: 'Plow and first harrow',
        scheduledOn: daysAgo(54),
        daysAfterPlanting: -14,
        status: PlannedActivityStatus.done,
        logbookEntryId: 'log-1',
        completedOn: daysAgo(44),
        createdAt: daysAgo(60),
      ),
      PlannedActivity(
        id: 'plan-2',
        declarationId: 'decl-juan-ampalaya',
        farmerId: juanId,
        activity: ActivityType.fertilizing,
        title: 'Apply basal fertilizer',
        scheduledOn: daysAgo(40),
        daysAfterPlanting: 0,
        suggestedInput: 'Complete 14-14-14 + compost',
        suggestedQtyPerHa: 4,
        unit: 'bags',
        status: PlannedActivityStatus.done,
        logbookEntryId: 'log-3',
        completedOn: daysAgo(38),
        createdAt: daysAgo(60),
      ),
      PlannedActivity(
        id: 'plan-3',
        declarationId: 'decl-juan-ampalaya',
        farmerId: juanId,
        activity: ActivityType.pestControl,
        title: 'Scheduled protective spray',
        scheduledOn: daysAgo(3),
        daysAfterPlanting: 37,
        suggestedInput: 'Cypermethrin / fungicide rotation',
        suggestedQtyPerHa: 0.5,
        unit: 'L',
        createdAt: daysAgo(60),
      ),
      PlannedActivity(
        id: 'plan-4',
        declarationId: 'decl-juan-ampalaya',
        farmerId: juanId,
        activity: ActivityType.irrigation,
        title: 'Irrigate',
        scheduledOn: daysFromNow(1),
        daysAfterPlanting: 41,
        createdAt: daysAgo(60),
      ),
      PlannedActivity(
        id: 'plan-5',
        declarationId: 'decl-juan-ampalaya',
        farmerId: juanId,
        activity: ActivityType.fertilizing,
        title: 'Flowering-stage fertilizer',
        scheduledOn: daysFromNow(4),
        daysAfterPlanting: 44,
        suggestedInput: 'Urea 46-0-0',
        suggestedQtyPerHa: 1,
        unit: 'bags',
        createdAt: daysAgo(60),
      ),
      PlannedActivity(
        id: 'plan-6',
        declarationId: 'decl-juan-ampalaya',
        farmerId: juanId,
        activity: ActivityType.harvesting,
        title: 'Harvest — pick 1',
        // Planted 40 days ago + 70 days = the declaration's harvest date.
        scheduledOn: daysFromNow(30),
        daysAfterPlanting: 70,
        createdAt: daysAgo(60),
      ),
    ];

    // ── Production report (realised P&L for the okra project + past season) ─
    final productionReports = <ProductionReport>[
      ProductionReport(
        id: 'prod-juan-okra',
        declarationId: 'decl-juan-okra',
        farmerId: juanId,
        actualYieldKg: 690,
        actualPricePerKg: 36.75,
        harvestedOn: daysAgo(90),
        lossKg: 30,
        soldToChannel: SalesChannel.bagsakan,
        buyerName: 'Tubungan Municipal Bagsakan',
        bagsakanId: bagsakanTubunganId,
        notes: 'Good season; minor rejects from fruit borer.',
        createdAt: daysAgo(90),
      ),
    ];

    // Last cycle for eight members, recorded by the technician in post-harvest
    // interviews: the same crop on the same plot, harvested 10–24 days before
    // the current planting went in, and sold to the bagsakan the member
    // usually delivers to — so the delivery record and the interview agree.
    // Actual yield lands within ±10% of what the plot was expected to give.
    const pastSeasons = <(int member, double yieldFactor, double priceFactor)>[
      (1, 0.96, 1.02),
      (2, 0.92, 0.97),
      (3, 1.02, 1.00),
      (4, 0.90, 0.95),
      (20, 0.97, 1.04),
      (22, 0.94, 0.98),
      (34, 1.00, 1.01),
      (39, 0.93, 0.96),
    ];
    final today = daysFromNow(0);
    for (var k = 1; k <= pastSeasons.length; k++) {
      final (m, yieldFactor, priceFactor) = pastSeasons[k - 1];
      final plot = plots[m]!;
      final crop = CropCatalog.byIdOrFirst(plot.cropId);
      final beforePlanting =
          plot.planted.isBefore(today) ? plot.planted : today;
      final harvested = beforePlanting.subtract(Duration(days: 8 + k * 2));
      final planted =
          harvested.subtract(Duration(days: crop.growthDurationDays));
      final expected = expectedKg(plot.cropId, plot.areaHa);
      final actual = (expected * yieldFactor).roundToDouble();
      final bagsakan = bagsakans.firstWhere((b) => b.id == plot.bagsakanId);

      declarations.add(CropDeclaration(
        id: 'decl-past-$k',
        farmerId: 'bg-farmer-$m',
        farmId: 'bg-farm-$m',
        cropId: plot.cropId,
        variety: crop.name,
        areaHa: plot.areaHa,
        plantingDate: planted,
        expectedHarvestDate: harvested,
        expectedYieldKg: expected,
        barangay: plot.barangay,
        status: DeclarationStatus.harvested,
        projectedPricePerKg: crop.baselinePricePerKg,
        bagsakanId: bagsakan.id,
        recordedBy: technicianId,
        notes: 'Last harvest recorded during technician interview.',
        createdAt: planted,
      ));
      productionReports.add(ProductionReport(
        id: 'prod-past-$k',
        declarationId: 'decl-past-$k',
        farmerId: 'bg-farmer-$m',
        actualYieldKg: actual,
        actualPricePerKg: double.parse(
            (crop.baselinePricePerKg * priceFactor).toStringAsFixed(2)),
        harvestedOn: harvested,
        lossKg: (actual * 0.04).roundToDouble(),
        soldToChannel: SalesChannel.bagsakan,
        buyerName: bagsakan.name,
        bagsakanId: bagsakan.id,
        recordedBy: technicianId,
        notes: 'Recorded by technician during post-harvest interview.',
        createdAt: harvested,
      ));
    }

    // ── Cooperative demand ─────────────────────────────────────────────────
    // Declared demand takes precedence over the municipal baseline, so the
    // saturation panels show cooperative-sourced figures out of the box.
    final demandSignals = <DemandSignal>[
      DemandSignal(
        id: 'demand-1',
        cooperativeId: coopId,
        cropId: 'ampalaya',
        periodStart: daysAgo(15),
        periodEnd: daysFromNow(45),
        demandTons: 34,
        buyerType: BuyerType.bagsakan,
        pricePerKg: 40,
        buyerName: 'Tubungan Bagsakan',
        notes: 'Weekly consolidation every Tuesday and Friday.',
        createdAt: daysAgo(15),
      ),
      DemandSignal(
        id: 'demand-2',
        cooperativeId: coopId,
        cropId: 'eggplant',
        periodStart: daysAgo(10),
        periodEnd: daysFromNow(50),
        demandTons: 52,
        buyerType: BuyerType.institutional,
        pricePerKg: 44,
        buyerName: 'DepEd school feeding programme',
        createdAt: daysAgo(10),
      ),
      DemandSignal(
        id: 'demand-3',
        cooperativeId: coopId,
        cropId: 'pechay',
        periodStart: daysAgo(5),
        periodEnd: daysFromNow(25),
        demandTons: 18,
        buyerType: BuyerType.retail,
        pricePerKg: 35,
        buyerName: 'Iloilo City retailers',
        createdAt: daysAgo(5),
      ),
    ];

    // ── Barangay technician coverage ───────────────────────────────────────
    final assignments = <BarangayAssignment>[
      BarangayAssignment(
        id: 'assign-igpaho',
        barangay: 'Igpaho',
        technicianId: technicianId,
        role: UserRole.technician,
        technicianName: 'Rosario Beltran',
        contactNumber: '0929 471 8830',
        assignedAt: daysAgo(200),
      ),
      BarangayAssignment(
        id: 'assign-male',
        barangay: 'Male',
        technicianId: technicianId,
        role: UserRole.technician,
        technicianName: 'Rosario Beltran',
        contactNumber: '0929 471 8830',
        assignedAt: daysAgo(200),
      ),
    ];

    // ── Persist ────────────────────────────────────────────────────────────
    await cache.writeList('profiles', profiles.map((e) => e.toMap()).toList());
    final cooperative = cooperativeWithMembers(profiles
        .where((p) => p.role == UserRole.farmer && p.cooperativeId == coopId)
        .length);
    await cache.writeList('cooperatives', [cooperative.toMap()]);
    await cache.writeList(
        'bagsakans', bagsakans.map((e) => e.toMap()).toList());
    await cache.writeList('farms', farms.map((e) => e.toMap()).toList());
    await cache.writeList(
        'crop_declarations', declarations.map((e) => e.toMap()).toList());
    await cache.writeList('expenses', expenses.map((e) => e.toMap()).toList());
    await cache.writeList(
        'production_reports', productionReports.map((e) => e.toMap()).toList());
    // Each seeded harvest is one sale of what was left after losses — what
    // migration 011 does for a live harvest report — so its stock starts at
    // zero and its bagsakan delivery counts through the sales ledger.
    final cropOf = {for (final d in declarations) d.id: d.cropId};
    final sales = [
      for (final r in productionReports)
        if (r.actualYieldKg - r.lossKg > 0 && cropOf[r.declarationId] != null)
          BagsakanSale(
            id: 'sale-${r.id}',
            saleGroupId: 'sale-${r.id}',
            farmerId: r.farmerId,
            bagsakanId: r.bagsakanId,
            declarationId: r.declarationId,
            cropId: cropOf[r.declarationId]!,
            quantityKg: r.actualYieldKg - r.lossKg,
            pricePerKg: r.actualPricePerKg,
            channel: r.soldToChannel,
            buyerName: r.buyerName,
            soldOn: r.harvestedOn,
            recordedBy: r.recordedBy,
            createdAt: r.createdAt,
          ),
    ];
    await cache.writeList(
        'bagsakan_sales', sales.map((e) => e.toMap()).toList());
    await cache.writeList(
        'logbook_entries', logs.map((e) => e.toMap()).toList());
    await cache.writeList(
        'calamity_reports', calamities.map((e) => e.toMap()).toList());
    await cache.writeList(
        'market_channels', channels.map((e) => e.toMap()).toList());
    await cache.writeList(
        'planned_activities', planned.map((e) => e.toMap()).toList());
    await cache.writeList(
        'demand_signals', demandSignals.map((e) => e.toMap()).toList());
    await cache.writeList(
        'barangay_assignments', assignments.map((e) => e.toMap()).toList());

    await cache.writeObject(seededFlag, {'at': now.toIso8601String()});
  }
}
