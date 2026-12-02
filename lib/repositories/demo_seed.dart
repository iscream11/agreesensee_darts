import '../core/cache/local_cache.dart';
import '../core/constants/app_constants.dart';
import '../models/bagsakan.dart';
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

/// Seeds the local cache with realistic sample data the first time the app runs
/// in demo mode. The dataset is deliberately shaped so the analytical engines
/// produce meaningful output:
///
/// * Ampalaya is over-planted by 18 of 48 association members, with harvests
///   clustering into a five-week band → a **High** Market Saturation Index and
///   a congested harvest peak. Eggplant lands near balance and the remaining
///   crops have headroom, so the bands are all demonstrable rather than every
///   crop reading red.
/// * Juan Dela Cruz (the primary demo farmer) has declarations, expenses, a
///   logbook history, and a calamity report so every farmer screen is populated.
///
/// Demo sign-in accounts (any password works in demo mode):
///   • farmer@agrisense.ph      — Juan Dela Cruz (Farmer)
///   • technician@agrisense.ph  — Rosario Beltran (Technician)
///   • coop@agrisense.ph        — Maria Santos (Cooperative)
class DemoSeed {
  const DemoSeed._();

  static const String seededFlag = 'demo_seeded_v7';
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
    final cooperative = Cooperative(
      id: coopId,
      name: 'Tubungan Vegetable Growers Association',
      barangay: 'Zone I (Poblacion)',
      contactPerson: 'Maria Santos',
      contactNumber: '0917 555 0142',
      memberCount: 48,
      buyBackCapacityTons: 120,
      createdAt: daysAgo(400),
    );

    // ── Bagsakans (registered by Technicians from farmer interviews) ────────
    final bagsakans = <Bagsakan>[
      Bagsakan(
        id: bagsakanTubunganId,
        name: 'Tubungan Municipal Bagsakan',
        barangay: 'Zone I (Poblacion)',
        contactPerson: 'Nester T. Tabalina',
        contactNumber: '0917 555 0210',
        capacityTons: 85,
        cropDemandTons: const {
          'ampalaya': 14,
          'eggplant': 18,
          'okra': 12,
          'string_beans': 10,
          'tomato': 12,
          'squash': 10,
          'corn': 5,
          'pechay': 4,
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
        capacityTons: 65,
        cropDemandTons: const {
          'ampalaya': 10,
          'eggplant': 14,
          'okra': 8,
          'string_beans': 8,
          'tomato': 10,
          'squash': 8,
          'corn': 4,
          'pechay': 3,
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
    // Sized to a real upland vegetable association: smallholder plots of
    // 0.3–0.9 ha, ~30 ha planted across eight crops. Ampalaya is the cash crop
    // and is over-planted — 18 growers whose harvests cluster into a five-week
    // band — which is the coordination failure AgriSense exists to surface.
    // Eggplant lands near balance; the rest have headroom. The result is one
    // crop reading High, one Moderate, and six Low, rather than a wall of red.
    final declarations = <CropDeclaration>[];

    // Juan's own declarations.
    declarations.add(CropDeclaration(
      id: 'decl-juan-ampalaya',
      farmerId: juanId,
      farmId: juanFarmId,
      cropId: 'ampalaya',
      variety: 'Galaxy',
      areaHa: 1.0,
      plantingDate: daysAgo(40),
      expectedHarvestDate: daysFromNow(30),
      expectedYieldKg: 12000,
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
      variety: 'Casino',
      areaHa: 0.5,
      seedlingSowingDate: daysAgo(38),
      plantingDate: daysAgo(10),
      expectedHarvestDate: daysFromNow(70),
      expectedYieldKg: 9000,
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
      variety: 'Smooth Green',
      areaHa: 0.6,
      plantingDate: daysAgo(145),
      expectedHarvestDate: daysAgo(90),
      expectedYieldKg: 5400,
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
    // (crop, growers, base area, area step, first harvest day, harvest spread)
    const mix = <(String, int, double, double, int, int)>[
      ('ampalaya', 18, 0.85, 0.07, 20, 35),
      ('eggplant', 13, 0.45, 0.06, 25, 55),
      ('okra', 5, 0.35, 0.07, 30, 70),
      ('string_beans', 4, 0.40, 0.08, 35, 75),
      ('tomato', 3, 0.30, 0.08, 40, 80),
      ('squash', 3, 0.50, 0.08, 45, 85),
      ('corn', 1, 0.80, 0.0, 60, 1),
      ('pechay', 1, 0.30, 0.0, 22, 1),
    ];

    var member = 0;
    for (final (cropId, growers, baseArea, step, firstHarvest, spread) in mix) {
      final crop = CropCatalog.byIdOrFirst(cropId);
      for (var n = 0; n < growers; n++) {
        member++;
        final areaHa =
            double.parse((baseArea + (member % 6) * step).toStringAsFixed(2));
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
        // checked yet (pending), and some gave none (unverified).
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
          verification: status,
          verifiedBy:
              status == AccountVerification.verified ? technicianId : null,
          verifiedAt:
              status == AccountVerification.verified ? daysAgo(90) : null,
          defaultBagsakanId: targetBagsakan,
          createdAt: daysAgo(95),
        ));
        farms.add(Farm(
          id: farmId,
          ownerId: farmerId,
          barangay: brgy,
          totalAreaHa: double.parse((areaHa + 0.6).toStringAsFixed(2)),
          soilType: const ['Clay loam', 'Loam', 'Sandy loam'][member % 3],
          previousCrops: [cropId],
          createdAt: daysAgo(95),
        ));

        declarations.add(CropDeclaration(
          id: 'decl-bg-$member',
          farmerId: farmerId,
          farmId: farmId,
          cropId: cropId,
          variety: crop.name,
          areaHa: areaHa,
          plantingDate:
              harvest.subtract(Duration(days: crop.growthDurationDays)),
          expectedHarvestDate: harvest,
          expectedYieldKg: areaHa * crop.baselineYieldPerHa,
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
    final expenses = <Expense>[
      Expense(
        id: 'exp-1',
        declarationId: 'decl-juan-ampalaya',
        farmerId: juanId,
        category: ExpenseCategory.seed,
        description: 'Galaxy F1 ampalaya seeds (250g)',
        amount: 3200,
        incurredOn: daysAgo(44),
      ),
      Expense(
        id: 'exp-2',
        declarationId: 'decl-juan-ampalaya',
        farmerId: juanId,
        category: ExpenseCategory.fertilizer,
        description: 'Basal fertilizer application',
        amount: 6400,
        incurredOn: daysAgo(38),
        // Captured while logging the activity, not as a separate entry.
        logbookEntryId: 'log-3',
      ),
      Expense(
        id: 'exp-3',
        declarationId: 'decl-juan-ampalaya',
        farmerId: juanId,
        category: ExpenseCategory.labor,
        description: 'Land prep & trellising (8 man-days)',
        amount: 4000,
        incurredOn: daysAgo(38),
      ),
      Expense(
        id: 'exp-4',
        declarationId: 'decl-juan-ampalaya',
        farmerId: juanId,
        category: ExpenseCategory.irrigation,
        description: 'Pump fuel & water fees',
        amount: 1800,
        incurredOn: daysAgo(20),
      ),
      Expense(
        id: 'exp-5',
        declarationId: 'decl-juan-ampalaya',
        farmerId: juanId,
        category: ExpenseCategory.pesticide,
        description: 'Foliar spray vs. fruit fly',
        amount: 2100,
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
      ),
      LogbookEntry(
        id: 'log-2',
        farmerId: juanId,
        declarationId: 'decl-juan-ampalaya',
        activity: ActivityType.planting,
        title: 'Direct seeding of ampalaya',
        performedOn: daysAgo(40),
        inputUsed: 'Galaxy F1',
        quantity: 250,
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
        quantity: 200,
        unit: 'kg',
        cost: 6400,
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
        quantity: 1,
        unit: 'L',
        cost: 2100,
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
        affectedAreaHa: 0.4,
        lossPercent: 35,
        status: VerificationStatus.underReview,
        declarationId: 'decl-juan-ampalaya',
        cropId: 'ampalaya',
        estimatedLossValue: 18000,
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
        completedOn: daysAgo(54),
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
        completedOn: daysAgo(40),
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
        scheduledOn: daysFromNow(12),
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
        actualYieldKg: 5200,
        actualPricePerKg: 36.75,
        harvestedOn: daysAgo(90),
        lossKg: 200,
        soldToChannel: SalesChannel.bagsakan,
        buyerName: 'Tubungan Municipal Bagsakan',
        bagsakanId: bagsakanTubunganId,
        notes: 'Good season; minor rejects from fruit borer.',
        createdAt: daysAgo(90),
      ),
      for (var k = 1; k <= 8; k++)
        ProductionReport(
          id: 'prod-past-$k',
          declarationId: 'decl-past-$k',
          farmerId: 'bg-farmer-$k',
          actualYieldKg: 2400 + (k * 350),
          actualPricePerKg: 38 + (k % 6),
          harvestedOn: daysAgo(30 + k * 4),
          lossKg: 80,
          soldToChannel: SalesChannel.bagsakan,
          buyerName: bagsakans[k % bagsakans.length].name,
          bagsakanId: bagsakans[k % bagsakans.length].id,
          recordedBy: technicianId,
          notes: 'Recorded by technician during post-harvest interview.',
          createdAt: daysAgo(30 + k * 4),
        ),
    ];

    for (var k = 1; k <= 8; k++) {
      final crop = CropCatalog.crops[k % CropCatalog.crops.length];
      declarations.add(CropDeclaration(
        id: 'decl-past-$k',
        farmerId: 'bg-farmer-$k',
        farmId: 'bg-farm-$k',
        cropId: crop.id,
        variety: crop.name,
        areaHa: 0.45,
        plantingDate: daysAgo(30 + k * 4 + crop.growthDurationDays),
        expectedHarvestDate: daysAgo(30 + k * 4),
        expectedYieldKg: 2500 + (k * 350),
        barangay: barangays[k % barangays.length],
        status: DeclarationStatus.harvested,
        projectedPricePerKg: crop.baselinePricePerKg,
        bagsakanId: bagsakans[k % bagsakans.length].id,
        recordedBy: technicianId,
        notes: 'Last harvest recorded during technician interview.',
        createdAt: daysAgo(30 + k * 4 + crop.growthDurationDays),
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
    await cache.writeList('cooperatives', [cooperative.toMap()]);
    await cache.writeList(
        'bagsakans', bagsakans.map((e) => e.toMap()).toList());
    await cache.writeList('farms', farms.map((e) => e.toMap()).toList());
    await cache.writeList(
        'crop_declarations', declarations.map((e) => e.toMap()).toList());
    await cache.writeList('expenses', expenses.map((e) => e.toMap()).toList());
    await cache.writeList(
        'production_reports', productionReports.map((e) => e.toMap()).toList());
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
