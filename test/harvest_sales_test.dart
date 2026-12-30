import 'package:agrisense/core/config/app_config.dart';
import 'package:agrisense/core/logic/bagsakan_deliveries.dart';
import 'package:agrisense/core/logic/financial_engine.dart';
import 'package:agrisense/core/logic/harvest_submission.dart';
import 'package:agrisense/features/farmer/production_report_sheet.dart';
import 'package:agrisense/models/bagsakan.dart';
import 'package:agrisense/models/bagsakan_sale.dart';
import 'package:agrisense/models/crop_declaration.dart';
import 'package:agrisense/models/enums.dart';
import 'package:agrisense/models/production_report.dart';
import 'package:agrisense/providers/app_actions.dart';
import 'package:agrisense/providers/core_providers.dart';
import 'package:agrisense/providers/data_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Panel revision: the harvest form records each crop separately — its yield
/// and loss once, then any number of sales with their own quantity, price,
/// bagsakan and date — and everything that reads a harvest follows the sales.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const farmer = 'farmer-1';
  const tubungan = Bagsakan(
    id: 'hub-t',
    name: 'Tubungan Municipal Bagsakan',
    barangay: 'Zone I',
  );
  const leon = Bagsakan(id: 'hub-l', name: 'Leon Bagsakan', barangay: 'Leon');

  CropDeclaration decl(String id, String cropId) => CropDeclaration(
    id: id,
    farmerId: farmer,
    farmId: 'farm-1',
    cropId: cropId,
    variety: 'Lowland',
    areaHa: 0.1,
    plantingDate: DateTime(2026, 9, 1),
    expectedHarvestDate: DateTime(2026, 12, 20),
    expectedYieldKg: 100,
    barangay: 'Zone I',
    status: DeclarationStatus.active,
  );

  final eggplant = decl('d-egg', 'eggplant');
  final ampalaya = decl('d-amp', 'ampalaya');

  SaleDraft sale(
    double kg,
    double price,
    String hub,
    DateTime on, {
    SalesChannel channel = SalesChannel.bagsakan,
  }) => SaleDraft(
    quantityKg: kg,
    pricePerKg: price,
    channel: channel,
    bagsakanId: channel == SalesChannel.bagsakan ? hub : null,
    soldOn: on,
  );

  // The panel's example.
  HarvestLine eggLine() => HarvestLine(
    declaration: eggplant,
    yieldKg: 50,
    lossKg: 2,
    sales: [sale(40, 30, tubungan.id, DateTime(2026, 12, 29))],
  );
  HarvestLine ampLine() => HarvestLine(
    declaration: ampalaya,
    yieldKg: 40,
    sales: [sale(25, 45, leon.id, DateTime(2026, 12, 28))],
  );

  final today = DateTime(2026, 12, 29);
  var n = 0;
  String newId() => 'id-${n++}';

  HarvestSubmission submission(List<HarvestLine> lines) => HarvestSubmission(
    farmerId: farmer,
    harvestDate: DateTime(2026, 12, 29),
    lines: lines,
  );

  group('the panel example', () {
    test('remaining, each sales amount, and the total', () {
      final egg = eggLine();
      final amp = ampLine();
      expect(egg.salesAmount, 1200);
      expect(egg.remainingKg, 8);
      expect(amp.salesAmount, 1125);
      expect(amp.remainingKg, 15);
      expect(submission([egg, amp]).totalSales, 2325);
      expect(submission([egg, amp]).problem(today), isNull);
    });

    test('a second sale of the same crop, yield entered once', () {
      final egg = HarvestLine(
        declaration: eggplant,
        yieldKg: 50,
        lossKg: 2,
        sales: [
          sale(30, 30, tubungan.id, DateTime(2026, 12, 29)),
          sale(10, 35, leon.id, DateTime(2026, 12, 30)),
        ],
      );
      expect(egg.soldNowKg, 40);
      expect(egg.remainingKg, 8);
      expect(egg.salesAmount, 30 * 30 + 10 * 35);

      final out = submission([
        egg,
      ]).build(saleGroupId: 'g', newId: newId, now: DateTime(2026, 12, 30));
      expect(out.reports, hasLength(1), reason: 'one harvest report per crop');
      expect(out.reports.single.actualYieldKg, 50);
      expect(out.reports.single.lossKg, 2);
      expect(out.sales, hasLength(2));
      expect({for (final s in out.sales) s.bagsakanId}, {tubungan.id, leon.id});
      expect(
        out.reports.single.actualPricePerKg,
        closeTo((30 * 30 + 10 * 35) / 40, 1e-9),
        reason: 'the report keeps the weighted average price',
      );
      expect(out.declarations.single.status, DeclarationStatus.harvested);
    });
  });

  group('what is refused', () {
    String? problem(HarvestLine l) => submission([l]).problem(today);

    test('sold plus lost above the yield', () {
      final over = HarvestLine(
        declaration: eggplant,
        yieldKg: 50,
        lossKg: 2,
        sales: [sale(49, 30, tubungan.id, DateTime(2026, 12, 29))],
      );
      expect(over.remainingKg, -1);
      expect(problem(over), contains('Sold plus lost cannot exceed'));
      expect(
        () => submission([
          over,
        ]).build(saleGroupId: 'g', newId: newId, now: DateTime(2026, 12, 29)),
        throwsA(isA<Exception>()),
      );
      // Exactly the yield is allowed.
      expect(
        problem(
          HarvestLine(
            declaration: eggplant,
            yieldKg: 50,
            lossKg: 2,
            sales: [sale(48, 30, tubungan.id, DateTime(2026, 12, 29))],
          ),
        ),
        isNull,
      );
    });

    test(
      'no yield, no sale, zero quantity or price, no bagsakan, future date',
      () {
        HarvestLine line({double? yieldKg = 50, List<SaleDraft>? sales}) =>
            HarvestLine(
              declaration: eggplant,
              yieldKg: yieldKg,
              sales:
                  sales ?? [sale(10, 30, tubungan.id, DateTime(2026, 12, 29))],
            );
        expect(problem(line(yieldKg: null)), contains('actual yield'));
        expect(problem(line(yieldKg: 0)), contains('actual yield'));
        expect(problem(line(sales: [])), contains('at least one sale'));
        expect(
          problem(line(sales: [sale(0, 30, tubungan.id, today)])),
          contains('quantity sold above 0'),
        );
        expect(
          problem(line(sales: [sale(-5, 30, tubungan.id, today)])),
          contains('quantity sold above 0'),
        );
        expect(
          problem(line(sales: [sale(10, 0, tubungan.id, today)])),
          contains('selling price'),
        );
        expect(
          problem(
            line(
              sales: [
                SaleDraft(
                  quantityKg: 10,
                  pricePerKg: 30,
                  soldOn: DateTime(2026, 12, 29),
                ),
              ],
            ),
          ),
          contains('Choose which bagsakan'),
        );
        expect(
          problem(
            line(sales: [sale(10, 30, tubungan.id, DateTime(2027, 1, 5))]),
          ),
          contains('cannot be in the future'),
        );
        expect(submission(const []).problem(today), isNotNull);
      },
    );

    test('a sale through a trader needs no bagsakan', () {
      expect(
        submission([
          HarvestLine(
            declaration: eggplant,
            yieldKg: 50,
            sales: [
              sale(
                10,
                30,
                tubungan.id,
                DateTime(2026, 12, 29),
                channel: SalesChannel.trader,
              ),
            ],
          ),
        ]).problem(today),
        isNull,
      );
    });
  });

  group('everything that reads a harvest follows its sales', () {
    final built = submission([
      eggLine(),
      ampLine(),
    ]).build(saleGroupId: 'g', newId: newId, now: DateTime(2026, 12, 30));

    test(
      'profit and loss counts only what was sold, at each sale\'s price',
      () {
        final report = built.reports.firstWhere(
          (r) => r.declarationId == eggplant.id,
        );
        final sales = built.sales
            .where((s) => s.declarationId == eggplant.id)
            .toList();
        final realized = FinancialEngine.realized(
          report: report,
          areaHa: 0.1,
          expenses: const [],
          sales: sales,
        );
        expect(realized.revenue, 1200, reason: '40 kg × ₱30, not 50 kg');
        expect(realized.yieldKg, 40);

        final legacy = FinancialEngine.realized(
          report: report,
          areaHa: 0.1,
          expenses: const [],
        );
        expect(legacy.revenue, report.actualYieldKg * report.actualPricePerKg);
      },
    );

    test('a bagsakan receives what was sold there, not the whole harvest', () {
      final egg = built.reports.firstWhere(
        (r) => r.declarationId == eggplant.id,
      );
      final traderSale = BagsakanSale(
        id: 'trader',
        saleGroupId: 'g2',
        farmerId: farmer,
        declarationId: eggplant.id,
        cropId: 'eggplant',
        quantityKg: 8,
        pricePerKg: 25,
        channel: SalesChannel.trader,
        soldOn: DateTime(2026, 12, 31),
      );
      final deliveries = bagsakanDeliveries(
        reports: [egg],
        sales: [
          ...built.sales.where((s) => s.declarationId == eggplant.id),
          traderSale,
        ],
      );
      expect(deliveries, hasLength(1));
      expect(deliveries.single.bagsakanId, tubungan.id);
      expect(deliveries.single.actualYieldKg, 40);
      expect(deliveries.single.actualPricePerKg, 30);
    });

    test('a report with no sales rows still counts as before', () {
      final legacy = ProductionReport(
        id: 'old',
        declarationId: 'd-old',
        farmerId: farmer,
        actualYieldKg: 120,
        actualPricePerKg: 20,
        harvestedOn: DateTime(2026, 10, 1),
        bagsakanId: leon.id,
      );
      expect(bagsakanDeliveries(reports: [legacy], sales: const []), [legacy]);
    });
  });

  group('the form', () {
    late ProviderContainer container;

    setUp(() async {
      AppConfig.hydrateFromEnv(url: '', anonKey: '');
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
    });

    tearDown(() {
      // Riverpod can throw "Future already completed" while disposing a
      // provider that finished under the test's fake clock. Nothing is left
      // to clean up when it does.
      try {
        container.dispose();
      } on StateError {
        // ignored on purpose
      }
    });

    Future<void> seed(WidgetTester tester) => tester.runAsync(() async {
      await container.read(declarationRepositoryProvider).save(eggplant);
      await container.read(declarationRepositoryProvider).save(ampalaya);
      await container.read(bagsakanRepositoryProvider).save(tubungan);
      await container.read(bagsakanRepositoryProvider).save(leon);
    });

    Future<void> open(WidgetTester tester, {bool fromPlanting = true}) async {
      tester.view.physicalSize = const Size(420, 4200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) => TextButton(
                  onPressed: () => fromPlanting
                      ? showProductionReportSheet(context, ref, eggplant)
                      : showHarvestSalesSheet(context, farmerId: farmer),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      // The sheet's providers are resolved on the real event loop first:
      // their first evaluation under the test's fake clock never completes.
      await tester.runAsync(() async {
        await container.read(declarationsForFarmerProvider(farmer).future);
        await container.read(productionForFarmerProvider(farmer).future);
        await container.read(bagsakanSalesForFarmerProvider(farmer).future);
        await container.read(bagsakansProvider.future);
        await container.read(expectedBagsakanForFarmerProvider(farmer).future);
      });
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    Finder field(String key) => find.descendant(
      of: find.byKey(ValueKey(key)),
      matching: find.byType(TextFormField),
    );

    Future<void> pickBagsakan(
      WidgetTester tester,
      String key,
      String label,
    ) async {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    testWidgets(
      'offers every crop; opened from a planting its crop is ticked',
      (tester) async {
        await seed(tester);
        await open(tester);
        for (final c in [
          'ampalaya',
          'eggplant',
          'okra',
          'string_beans',
          'tomato',
          'corn',
          'squash',
          'pechay',
        ]) {
          expect(
            find.byKey(ValueKey('harvest-check-$c')),
            findsOneWidget,
            reason: c,
          );
        }
        expect(
          tester
              .widget<CheckboxListTile>(
                find.byKey(const ValueKey('harvest-check-eggplant')),
              )
              .value,
          isTrue,
        );
        expect(
          tester
              .widget<CheckboxListTile>(
                find.byKey(const ValueKey('harvest-check-ampalaya')),
              )
              .value,
          isFalse,
        );
        expect(find.text('No planting to harvest'), findsNWidgets(6));
        expect(
          find.byKey(const ValueKey('harvest-qty-eggplant-0')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<FilledButton>(find.byKey(const ValueKey('harvest-save')))
              .onPressed,
          isNull,
          reason: 'nothing is filled in yet',
        );
      },
    );

    testWidgets('your example: totals, remaining, a second sale, and saving', (
      tester,
    ) async {
      await seed(tester);
      await open(tester, fromPlanting: false);

      // Eggplant: yield 50, loss 2, sell 40 at ₱30 at Tubungan.
      await tester.tap(find.byKey(const ValueKey('harvest-check-eggplant')));
      await tester.pumpAndSettle();
      await tester.enterText(field('harvest-yield-eggplant'), '50');
      await tester.enterText(field('harvest-loss-eggplant'), '2');
      await tester.enterText(field('harvest-qty-eggplant-0'), '40');
      await tester.enterText(field('harvest-price-eggplant-0'), '30');
      await tester.pump();
      await pickBagsakan(
        tester,
        'harvest-hub-eggplant-0',
        'Tubungan Municipal Bagsakan (Zone I)',
      );
      expect(find.text('Sales amount: ₱1,200'), findsOneWidget);
      expect(find.text('Remaining: 8 kg'), findsOneWidget);

      // Ampalaya: yield 40, sell 25 at ₱45 at Leon.
      await tester.tap(find.byKey(const ValueKey('harvest-check-ampalaya')));
      await tester.pumpAndSettle();
      await tester.enterText(field('harvest-yield-ampalaya'), '40');
      await tester.enterText(field('harvest-qty-ampalaya-0'), '25');
      await tester.enterText(field('harvest-price-ampalaya-0'), '45');
      await tester.pump();
      await pickBagsakan(
        tester,
        'harvest-hub-ampalaya-0',
        'Leon Bagsakan (Leon)',
      );
      expect(find.text('Remaining: 15 kg'), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('harvest-total'))).data,
        '₱2,325',
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('harvest-save')))
            .onPressed,
        isNotNull,
      );

      // Selling more than is left turns the crop red and disables Save.
      await tester.enterText(field('harvest-qty-eggplant-0'), '49');
      await tester.pump();
      expect(find.text('Over by 1 kg'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('harvest-save')))
            .onPressed,
        isNull,
      );

      // Back to 30 kg here, and the other 10 kg sold on another day.
      await tester.enterText(field('harvest-qty-eggplant-0'), '30');
      await tester.tap(find.byKey(const ValueKey('harvest-add-sale-eggplant')));
      await tester.pumpAndSettle();
      await tester.enterText(field('harvest-qty-eggplant-1'), '10');
      await tester.enterText(field('harvest-price-eggplant-1'), '35');
      await tester.pump();
      await pickBagsakan(
        tester,
        'harvest-hub-eggplant-1',
        'Leon Bagsakan (Leon)',
      );
      expect(find.text('Remaining: 8 kg'), findsOneWidget);
      expect(find.text('Sales: ₱1,250'), findsOneWidget);

      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('harvest-save')));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();

      // Recorded per crop, deducted from the yield, and the bagsakans updated.
      await tester.runAsync(() async {
        final reports = await container
            .read(productionRepositoryProvider)
            .forFarmer(farmer);
        expect(reports, hasLength(2));
        final stock = await container.read(
          availableYieldProvider(farmer).future,
        );
        expect(stock.availableFor('eggplant'), 8);
        expect(stock.availableFor('ampalaya'), 15);
        final sales = await container.read(
          bagsakanSalesForFarmerProvider(farmer).future,
        );
        expect(sales, hasLength(3));
        expect(
          sales.fold<double>(0, (s, x) => s + x.amount),
          30 * 30 + 10 * 35 + 25 * 45,
        );
        final deliveries = await container.read(
          bagsakanDeliveriesProvider.future,
        );
        double at(String hub, String crop) => deliveries
            .where((r) => r.bagsakanId == hub && r.declarationId == 'd-$crop')
            .fold(0.0, (s, r) => s + r.actualYieldKg);
        expect(at('hub-t', 'egg'), 30);
        expect(at('hub-l', 'egg'), 10);
        expect(at('hub-l', 'amp'), 25);
        final decls = await container
            .read(declarationRepositoryProvider)
            .forFarmer(farmer);
        expect(
          decls.every((d) => d.status == DeclarationStatus.harvested),
          isTrue,
        );
      });
      expect(find.text('Record harvest & drop-off (Gn Bagsak)'), findsNothing);
    });

    testWidgets('a harvested planting takes another sale without re-entering '
        'the yield', (tester) async {
      await seed(tester);
      await tester.runAsync(() async {
        await container
            .read(appActionsProvider)
            .recordHarvest(
              saleGroupId: 'first',
              submission: submission([eggLine()]),
            );
      });
      await open(tester, fromPlanting: false);
      await tester.tap(find.byKey(const ValueKey('harvest-check-eggplant')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('harvest-yield-eggplant')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('harvest-existing-eggplant')),
        findsOneWidget,
      );
      await tester.enterText(field('harvest-qty-eggplant-0'), '9');
      await tester.enterText(field('harvest-price-eggplant-0'), '30');
      await tester.pump();
      await pickBagsakan(
        tester,
        'harvest-hub-eggplant-0',
        'Leon Bagsakan (Leon)',
      );
      expect(find.text('Over by 1 kg'), findsOneWidget, reason: '8 kg left');
      await tester.enterText(field('harvest-qty-eggplant-0'), '8');
      await tester.pump();
      expect(find.text('Remaining: 0 kg'), findsOneWidget);
    });
  });
}
