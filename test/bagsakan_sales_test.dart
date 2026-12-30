import 'package:agrisense/core/config/app_config.dart';
import 'package:agrisense/core/logic/available_yield.dart';
import 'package:agrisense/features/shared/bagsakan_sale_sheet.dart';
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

/// Panel revision: each bagsakan has its own sale form, and a sale is deducted
/// from one available yield that every bagsakan's form shares.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const farmer = 'farmer-1';
  const hubA = Bagsakan(
    id: 'hub-a',
    name: 'Tubungan Bagsakan',
    barangay: 'Zone I',
  );
  const hubB = Bagsakan(
    id: 'hub-b',
    name: 'Guimbal Trading Post',
    barangay: 'Zone II',
  );

  CropDeclaration decl(String id, String cropId) => CropDeclaration(
    id: id,
    farmerId: farmer,
    farmId: 'farm-1',
    cropId: cropId,
    variety: 'Lowland',
    areaHa: 0.1,
    plantingDate: DateTime(2026, 6, 1),
    expectedHarvestDate: DateTime(2026, 8, 20),
    expectedYieldKg: 100,
    barangay: 'Zone I',
    status: DeclarationStatus.harvested,
  );

  ProductionReport harvest(
    String declId,
    double kg, {
    double loss = 0,
    DateTime? on,
  }) => ProductionReport(
    id: 'pr-$declId',
    declarationId: declId,
    farmerId: farmer,
    actualYieldKg: kg,
    actualPricePerKg: 40,
    harvestedOn: on ?? DateTime(2026, 9, 1),
    lossKg: loss,
  );

  // The panel's example: 50 kg eggplant, 50 kg string beans, 40 kg ampalaya.
  final declarations = [
    decl('d-egg', 'eggplant'),
    decl('d-sb', 'string_beans'),
    decl('d-amp', 'ampalaya'),
  ];
  final reports = [
    harvest('d-egg', 50),
    harvest('d-sb', 50),
    harvest('d-amp', 45, loss: 5),
  ];

  AvailableYield stockAfter(List<BagsakanSale> sales) => AvailableYield.from(
    farmerId: farmer,
    reports: reports,
    declarations: declarations,
    sales: sales,
  );

  // Every crop sold at ₱30/kg.
  Map<String, SaleLine> lines(Map<String, double> kgs) => {
    for (final e in kgs.entries) e.key: SaleLine(kg: e.value, pricePerKg: 30),
  };

  var n = 0;
  String newId() => 'sale-${n++}';

  group('available yield', () {
    test('a sale at one bagsakan is what the next bagsakan sees', () {
      final start = stockAfter(const []);
      expect(start.availableFor('eggplant'), 50);
      expect(start.availableFor('string_beans'), 50);
      expect(
        start.availableFor('ampalaya'),
        40,
        reason: '45 harvested − 5 lost',
      );

      final atHubA = start.allocate(
        saleGroupId: 'g1',
        bagsakanId: hubA.id,
        soldOn: DateTime(2026, 9, 2),
        quantities: lines({'eggplant': 20}),
        newId: newId,
      );
      final atHubB = stockAfter(atHubA);
      expect(atHubB.availableFor('eggplant'), 30);
      expect(atHubB.availableFor('string_beans'), 50);
      expect(atHubB.availableFor('ampalaya'), 40);
    });

    test('zero, negative and more than available are refused', () {
      final stock = stockAfter(const []);
      expect(stock.problemWith('eggplant', 0), isNotNull);
      expect(stock.problemWith('eggplant', -5), isNotNull);
      expect(
        stock.problemWith('eggplant', 50.5),
        contains('Only 50 kg of Eggplant'),
      );
      expect(stock.problemWith('eggplant', 50), isNull);
      expect(
        stock.problemWith('okra', 1),
        isNotNull,
        reason: 'nothing harvested, nothing to sell',
      );

      Object? refused(Map<String, double> q) {
        try {
          stock.allocate(
            saleGroupId: 'g',
            bagsakanId: hubA.id,
            soldOn: DateTime(2026, 9, 2),
            quantities: lines(q),
            newId: newId,
          );
          return null;
        } on SaleRejected catch (e) {
          return e;
        }
      }

      expect(refused({}), isA<SaleRejected>());
      expect(refused({'eggplant': 0}), isA<SaleRejected>());
      expect(refused({'eggplant': -1}), isA<SaleRejected>());
      // One bad line refuses the whole sale, the good line included.
      expect(
        refused({'string_beans': 10, 'eggplant': 60}),
        isA<SaleRejected>(),
      );
    });

    test('a sale date in the future is refused', () {
      expect(
        () => stockAfter(const []).allocate(
          saleGroupId: 'g',
          bagsakanId: hubA.id,
          soldOn: DateTime.now().add(const Duration(days: 2)),
          quantities: lines({'eggplant': 5}),
          newId: newId,
        ),
        throwsA(isA<SaleRejected>()),
      );
    });

    test('a sale draws on the oldest harvest first', () {
      final stock = AvailableYield.from(
        farmerId: farmer,
        declarations: [decl('old', 'eggplant'), decl('new', 'eggplant')],
        reports: [
          harvest('new', 40, on: DateTime(2026, 10, 1)),
          harvest('old', 15, on: DateTime(2026, 8, 1)),
        ],
        sales: const [],
      );
      expect(stock.availableFor('eggplant'), 55);
      final rows = stock.allocate(
        saleGroupId: 'g',
        bagsakanId: hubA.id,
        soldOn: DateTime(2026, 10, 2),
        quantities: lines({'eggplant': 20}),
        newId: newId,
      );
      expect(
        [for (final r in rows) (r.declarationId, r.quantityKg)],
        [('old', 15.0), ('new', 5.0)],
      );
    });
  });

  group('recording a sale (demo mode, real repositories)', () {
    late ProviderContainer container;

    setUp(() async {
      AppConfig.hydrateFromEnv(url: '', anonKey: '');
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      for (final d in declarations) {
        await container.read(declarationRepositoryProvider).save(d);
      }
      for (final r in reports) {
        await container.read(productionRepositoryProvider).save(r);
      }
    });

    tearDown(() => container.dispose());

    Future<List<BagsakanSale>> sell(
      String hub,
      Map<String, double> q, {
      String? group,
    }) => container
        .read(appActionsProvider)
        .recordBagsakanSales(
          saleGroupId: group ?? 'g-${n++}',
          farmerId: farmer,
          bagsakanId: hub,
          soldOn: DateTime(2026, 9, 2),
          quantities: lines(q),
        );

    Future<double> available(String crop) async => (await container.read(
      availableYieldProvider(farmer).future,
    )).availableFor(crop);

    test('records the sale and deducts it from the shared yield', () async {
      await sell(hubA.id, {'eggplant': 20});
      expect(await available('eggplant'), 30);

      await sell(hubB.id, {'eggplant': 30, 'ampalaya': 10});
      expect(await available('eggplant'), 0);
      expect(await available('ampalaya'), 30);

      final sales = await container.read(
        bagsakanSalesForFarmerProvider(farmer).future,
      );
      expect(sales.where((s) => s.bagsakanId == hubA.id).single.quantityKg, 20);
    });

    test(
      'a quantity above what is left is refused and nothing is written',
      () async {
        await sell(hubA.id, {'eggplant': 20});
        await expectLater(
          sell(hubB.id, {'string_beans': 5, 'eggplant': 31}),
          throwsA(isA<SaleRejected>()),
        );
        expect(await available('eggplant'), 30);
        expect(await available('string_beans'), 50);
      },
    );

    test('the same submission sent twice deducts once', () async {
      await sell(hubA.id, {'eggplant': 20}, group: 'retry');
      await sell(hubA.id, {'eggplant': 20}, group: 'retry');
      expect(await available('eggplant'), 30);
    });
  });

  group('a bagsakan\'s sale form', () {
    testWidgets(
      'shows available kg, asks for kg when ticked, deducts on submit',
      (tester) async {
        AppConfig.hydrateFromEnv(url: '', anonKey: '');
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        );
        addTearDown(() {
          // Riverpod can throw "Future already completed" while disposing a
          // provider that finished under the test's fake clock.
          try {
            container.dispose();
          } on StateError {
            // ignored on purpose
          }
        });
        await tester.runAsync(() async {
          for (final d in declarations) {
            await container.read(declarationRepositoryProvider).save(d);
          }
          for (final r in reports) {
            await container.read(productionRepositoryProvider).save(r);
          }
        });

        Future<void> openForm(Bagsakan hub) async {
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: MaterialApp(
                home: Scaffold(
                  body: Builder(
                    builder: (context) => TextButton(
                      key: ValueKey('open-${hub.id}'),
                      onPressed: () => showBagsakanSaleSheet(
                        context,
                        bagsakan: hub,
                        farmerId: farmer,
                      ),
                      child: Text('Open ${hub.name}'),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(ValueKey('open-${hub.id}')));
          await tester.pumpAndSettle();
        }

        tester.view.physicalSize = const Size(400, 1400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await openForm(hubA);
        expect(find.text('Record sale at Tubungan Bagsakan'), findsOneWidget);
        expect(find.text('50 kg available'), findsNWidgets(2));
        expect(find.text('40 kg available'), findsOneWidget);
        expect(find.text('No harvest recorded'), findsNWidgets(5));
        expect(find.byKey(const ValueKey('sale-qty-eggplant')), findsNothing);

        await tester.tap(find.byKey(const ValueKey('sale-check-eggplant')));
        await tester.pump();
        final qty = find.descendant(
          of: find.byKey(const ValueKey('sale-qty-eggplant')),
          matching: find.byType(TextFormField),
        );
        expect(qty, findsOneWidget);

        // Too much is refused by the form itself.
        await tester.enterText(qty, '60');
        await tester.tap(find.byKey(const ValueKey('bagsakan-sale-submit')));
        await tester.pump();
        expect(
          find.text('Only 50 kg of Eggplant is available'),
          findsOneWidget,
        );

        await tester.enterText(qty, '20');
        await tester.enterText(
          find.descendant(
            of: find.byKey(const ValueKey('sale-price-eggplant')),
            matching: find.byType(TextFormField),
          ),
          '30',
        );
        await tester.pump();
        expect(find.text('After this sale: 30 kg left'), findsOneWidget);
        await tester.runAsync(() async {
          await tester.tap(find.byKey(const ValueKey('bagsakan-sale-submit')));
          await Future<void>.delayed(const Duration(milliseconds: 200));
        });
        await tester.pumpAndSettle();

        // The next bagsakan's form opens with the reduced figure.
        await openForm(hubB);
        expect(
          find.text('Record sale at Guimbal Trading Post'),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('sale-available-eggplant')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey('sale-available-eggplant')),
              )
              .data,
          '30 kg available',
        );
      },
    );
  });
}
