import 'package:agrisense/core/widgets/form_fields.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget host(
    TextEditingController controller, {
    ValueChanged<String>? onChanged,
  }) => MaterialApp(
    home: Scaffold(
      body: Form(
        child: FarmAreaField(
          key: const ValueKey('area'),
          label: 'Farm area (ha)',
          controller: controller,
          onChanged: onChanged,
        ),
      ),
    ),
  );

  test('the list runs in tenths to 5.0 ha, then halves to 10.0 ha', () {
    final labels = FarmAreaField.options.map(FarmAreaField.labelOf);
    expect(labels.first, '0.1 ha');
    expect(labels, containsAll(['0.5 ha', '1.0 ha', '1.3 ha', '3.0 ha']));
    expect(labels, isNot(contains('5.1 ha')));
    expect(labels, contains('5.5 ha'));
    expect(labels.last, '10.0 ha');
    expect(FarmAreaField.textOf(3), '3.0');
    expect(FarmAreaField.textOf(0.5), '0.5');
  });

  testWidgets('an area can be typed, including one off the list', (
    tester,
  ) async {
    final controller = TextEditingController();
    await tester.pumpWidget(host(controller));

    await tester.enterText(find.byKey(const ValueKey('area')), '1.25');
    expect(controller.text, '1.25');
    // Letters and a second decimal point are not accepted.
    await tester.enterText(find.byKey(const ValueKey('area')), '2.5.1ha');
    expect(controller.text, isNot(contains('ha')));
  });

  testWidgets('picking from the list writes the area with one decimal', (
    tester,
  ) async {
    final controller = TextEditingController();
    String? changed;
    await tester.pumpWidget(host(controller, onChanged: (v) => changed = v));

    await tester.tap(find.byTooltip('Choose an area'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('0.5 ha').last);
    await tester.pumpAndSettle();

    expect(controller.text, '0.5');
    expect(changed, '0.5');
    expect(find.text('0.5'), findsOneWidget);

    // Still editable after a pick.
    await tester.enterText(find.byKey(const ValueKey('area')), '0.75');
    expect(controller.text, '0.75');
    expect(tester.takeException(), isNull);
  });

  testWidgets('with a limit, only areas up to the free land are listed', (
    tester,
  ) async {
    final controller = TextEditingController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FarmAreaField(
            label: 'Area to plant (ha)',
            controller: controller,
            maxHa: 0.75,
          ),
        ),
      ),
    );

    await tester.tap(find.byTooltip('Choose an area'));
    await tester.pumpAndSettle();
    expect(find.text('0.7 ha'), findsOneWidget);
    expect(find.text('0.8 ha'), findsNothing);
    await tester.ensureVisible(find.text('0.75 ha (all available)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('0.75 ha (all available)'));
    await tester.pumpAndSettle();
    expect(controller.text, '0.75');
  });

  testWidgets('with no free land the list is off, typing still works', (
    tester,
  ) async {
    final controller = TextEditingController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FarmAreaField(
            key: const ValueKey('area'),
            label: 'Area to plant (ha)',
            controller: controller,
            maxHa: 0,
          ),
        ),
      ),
    );
    expect(
      tester
          .widget<PopupMenuButton<double>>(find.byType(PopupMenuButton<double>))
          .enabled,
      isFalse,
    );
    await tester.enterText(find.byKey(const ValueKey('area')), '0.5');
    expect(controller.text, '0.5');
  });
}
