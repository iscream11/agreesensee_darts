import 'package:agrisense/core/logic/record_scope.dart';
import 'package:agrisense/core/logic/saturation_engine.dart';
import 'package:agrisense/core/theme/app_colors.dart';
import 'package:agrisense/core/widgets/form_fields.dart';
import 'package:agrisense/models/crop_declaration.dart';
import 'package:agrisense/models/enums.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The crop picker must flag oversupplied crops inline without a layout error,
/// and the closed field must carry the selected crop's badge.
void main() {
  testWidgets('dropdown shows a saturation badge per crop', (tester) async {
    // Results are computed by the engine from real declarations and recorded
    // demand, so the badge reflects exactly what a dashboard would show.
    final window = SaturationWindow.next(90);
    SaturationResult res(
      String id, {
      required double supplyKg,
      double? demandTons,
    }) {
      final declarations = [
        CropDeclaration(
          id: 'd-$id',
          farmerId: 'f-$id',
          farmId: 'farm-$id',
          cropId: id,
          variety: '',
          areaHa: 0.1,
          plantingDate: window.start.subtract(const Duration(days: 30)),
          expectedHarvestDate: window.start.add(const Duration(days: 10)),
          expectedYieldKg: supplyKg,
          barangay: 'Igpaho',
          status: DeclarationStatus.active,
        ),
      ];
      return SaturationEngine.forCrop(
        cropId: id,
        declarations: declarations,
        window: window,
        demand: demandTons == null
            ? null
            : DemandFigure(
                tons: demandTons,
                source: DemandSource.cooperative,
                contributorCount: 1,
              ),
      );
    }

    final byCrop = {
      'ampalaya': res('ampalaya', supplyKg: 1500, demandTons: 1), // 150%
      'okra': res('okra', supplyKg: 1000, demandTons: 1), // 100%
      'tomato': res('tomato', supplyKg: 500, demandTons: 1), // 50%
      'pechay': res('pechay', supplyKg: 500), // no demand on record
    };
    expect(byCrop['ampalaya']!.level, SaturationLevel.high);
    expect(byCrop['okra']!.level, SaturationLevel.moderate);
    expect(byCrop['tomato']!.level, SaturationLevel.low);
    expect(byCrop['pechay']!.level, isNull);
    expect(byCrop['pechay']!.supply.declarationCount, 1);
    expect(
      DeclarationScope.standing(
        cropId: 'pechay',
        harvestWindow: window,
      ).select([...byCrop['pechay']!.supply.declarations]).length,
      1,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppDropdown<String>(
            label: 'Crop',
            value: 'ampalaya',
            items: const ['ampalaya', 'okra', 'tomato', 'pechay'],
            itemLabel: (id) => id,
            itemTrailing: (id) => _badge(byCrop[id]),
            onChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Closed field shows the selected (oversupplied) crop's badge.
    expect(find.text('Oversupplied'), findsOneWidget);

    // Opening the menu lists every crop's badge.
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    expect(find.text('Oversupplied'), findsWidgets);
    expect(find.text('Near limit'), findsOneWidget);
    // A crop with no demand on record is labelled, not shown as open.
    expect(find.text('Not rated'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

// Mirror of the private _SaturationBadge to exercise the same rendering path.
Widget _badge(SaturationResult? r) {
  if (r == null) return const SizedBox.shrink();
  final (color, label) = switch (r.level) {
    SaturationLevel.high => (AppColors.riskHigh, 'Oversupplied'),
    SaturationLevel.moderate => (AppColors.riskModerate, 'Near limit'),
    SaturationLevel.low => (AppColors.riskLow, null),
    null => (AppColors.notRated, 'Not rated'),
  };
  final dot = Container(
    width: 8,
    height: 8,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
  if (label == null) return dot;
  return Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      dot,
      const SizedBox(width: 5),
      Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    ],
  );
}
