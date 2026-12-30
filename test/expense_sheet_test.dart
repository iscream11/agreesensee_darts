import 'package:agrisense/core/config/app_config.dart';
import 'package:agrisense/features/farmer/expense_sheet.dart';
import 'package:agrisense/models/enums.dart';
import 'package:agrisense/models/profile.dart';
import 'package:agrisense/providers/auth_controller.dart';
import 'package:agrisense/providers/core_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Panel revision: the Add expense category dropdown became a checklist. Each
/// ticked category carries its own description, amount and date, the amounts
/// add up on the Save button, and each becomes a separate expense.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;

  final farmer = Profile(
    id: 'farmer-1',
    email: 'f@example.com',
    firstName: 'Juan',
    lastName: 'Dela Cruz',
    role: UserRole.farmer,
  );

  setUp(() async {
    AppConfig.hydrateFromEnv(url: '', anonKey: '');
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        farmerContextProvider.overrideWithValue(farmer),
      ],
    );
  });

  tearDown(() => container.dispose());

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(420, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => showExpenseSheet(context, ref, 'decl-1'),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Finder check(String wire) => find.byKey(ValueKey('expense-check-$wire'));
  Finder field(String kind, String wire) => find.descendant(
    of: find.byKey(ValueKey('expense-$kind-$wire')),
    matching: find.byType(TextFormField),
  );
  Finder save() => find.byKey(const ValueKey('expense-save'));
  bool saveEnabled(WidgetTester t) =>
      t.widget<FilledButton>(save()).onPressed != null;

  testWidgets('lists every category as a checkbox, none ticked, Save off', (
    tester,
  ) async {
    await open(tester);
    for (final c in ExpenseCategory.values) {
      expect(check(c.wire), findsOneWidget, reason: c.label);
      expect(tester.widget<CheckboxListTile>(check(c.wire)).value, false);
    }
    expect(find.byType(DropdownButtonFormField<ExpenseCategory>), findsNothing);
    expect(find.text('Save • ₱0'), findsOneWidget);
    expect(saveEnabled(tester), isFalse);
  });

  testWidgets('ticking shows its fields; unticking hides them and drops the '
      'amount from the total', (tester) async {
    await open(tester);
    expect(field('amount', 'fertilizer'), findsNothing);

    await tester.tap(check('fertilizer'));
    await tester.pump();
    expect(field('description', 'fertilizer'), findsOneWidget);
    expect(field('amount', 'fertilizer'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('expense-date-fertilizer')),
      findsOneWidget,
    );
    expect(find.text('Description (optional)'), findsOneWidget);

    await tester.enterText(field('amount', 'fertilizer'), '1500');
    await tester.pump();
    expect(find.text('Save • ₱1,500'), findsOneWidget);

    await tester.tap(check('fertilizer'));
    await tester.pump();
    expect(field('amount', 'fertilizer'), findsNothing);
    expect(find.text('Save • ₱0'), findsOneWidget);
    expect(saveEnabled(tester), isFalse);
  });

  testWidgets('the total follows the typing across categories', (tester) async {
    await open(tester);
    for (final c in ['fertilizer', 'labor', 'transport']) {
      await tester.tap(check(c));
      await tester.pump();
    }
    await tester.enterText(field('amount', 'fertilizer'), '1500');
    await tester.enterText(field('amount', 'labor'), '800');
    await tester.enterText(field('amount', 'transport'), '200');
    await tester.pump();
    expect(find.text('Save • ₱2,500'), findsOneWidget);
    expect(saveEnabled(tester), isTrue);
  });

  testWidgets(
    'Save stays off while a ticked category has no amount above zero',
    (tester) async {
      await open(tester);
      await tester.tap(check('fertilizer'));
      await tester.tap(check('labor'));
      await tester.pump();
      await tester.enterText(field('amount', 'fertilizer'), '1500');
      await tester.pump();
      expect(saveEnabled(tester), isFalse, reason: 'labor has no amount');

      await tester.enterText(field('amount', 'labor'), '0');
      await tester.pump();
      expect(saveEnabled(tester), isFalse, reason: 'zero is not an amount');

      await tester.enterText(field('amount', 'labor'), '800');
      await tester.pump();
      expect(saveEnabled(tester), isTrue);
    },
  );

  testWidgets('each ticked category is saved as its own expense', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(check('fertilizer'));
    await tester.tap(check('labor'));
    await tester.tap(check('transport'));
    await tester.pump();
    await tester.enterText(field('description', 'fertilizer'), 'Urea 4 bags');
    await tester.enterText(field('amount', 'fertilizer'), '1500');
    await tester.enterText(field('amount', 'labor'), '800');
    await tester.enterText(field('amount', 'transport'), '200');
    await tester.pump();

    // A category that was ticked, filled in, then unticked is not saved.
    await tester.tap(check('irrigation'));
    await tester.pump();
    await tester.enterText(field('amount', 'irrigation'), '999');
    await tester.tap(check('irrigation'));
    await tester.pump();
    expect(find.text('Save • ₱2,500'), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(save());
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();

    final saved = await container
        .read(expenseRepositoryProvider)
        .forDeclaration('decl-1');
    expect(saved.length, 3);
    final byCategory = {for (final e in saved) e.category: e};
    expect(byCategory[ExpenseCategory.fertilizer]!.amount, 1500);
    expect(byCategory[ExpenseCategory.fertilizer]!.description, 'Urea 4 bags');
    expect(byCategory[ExpenseCategory.labor]!.amount, 800);
    expect(
      byCategory[ExpenseCategory.labor]!.description,
      '',
      reason: 'description is optional',
    );
    expect(byCategory[ExpenseCategory.transport]!.amount, 200);
    expect(saved.fold<double>(0, (s, e) => s + e.amount), 2500);
    expect(find.text('Add expense'), findsNothing, reason: 'sheet closed');
  });
}
