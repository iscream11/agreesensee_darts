import 'package:agrisense/core/logic/saturation_engine.dart';
import 'package:agrisense/models/bagsakan.dart';
import 'package:agrisense/models/demand_signal.dart';
import 'package:agrisense/models/enums.dart';
import 'package:flutter_test/flutter_test.dart';

Bagsakan _hub(String id, Map<String, double> demand) => Bagsakan(
  id: id,
  name: 'Hub $id',
  barangay: 'Zone I',
  cropDemandTons: demand,
);

void main() {
  final window = SaturationWindow.next(90, from: DateTime(2026, 12, 16));
  final hubs = [
    _hub('a', {'ampalaya': 10, 'okra': 8}),
    _hub('b', {'ampalaya': 18}),
    _hub('c', {'ampalaya': 14}),
  ];

  test('without cooperative demand, the hubs\' recorded demand is summed', () {
    final d = DemandFigure.resolve(
      cropId: 'ampalaya',
      signals: const [],
      bagsakans: hubs,
      window: window,
    );
    expect(d.source, DemandSource.bagsakan);
    expect(d.isRecorded, isTrue);
    expect(d.tons, closeTo(42, 1e-9));
    expect(d.contributorCount, 3);
    expect(d.provenance, 'recorded by 3 bagsakans');
  });

  test('hub demand is per 90 days and scales to a shorter window', () {
    final month = SaturationWindow.calendarMonth(DateTime(2027, 1, 1));
    final d = DemandFigure.resolve(
      cropId: 'ampalaya',
      signals: const [],
      bagsakans: hubs,
      window: month,
    );
    expect(d.tons, closeTo(42 * 31 / 90, 1e-9));
  });

  test('only hubs that recorded the crop count', () {
    final d = DemandFigure.resolve(
      cropId: 'okra',
      signals: const [],
      bagsakans: hubs,
      window: window,
    );
    expect(d.tons, closeTo(8, 1e-9));
    expect(d.contributorCount, 1);
  });

  test('a crop no hub and no cooperative recorded stays not rated', () {
    final d = DemandFigure.resolve(
      cropId: 'pechay',
      signals: const [],
      bagsakans: hubs,
      window: window,
    );
    expect(d.source, DemandSource.notRecorded);
    expect(d.isRecorded, isFalse);
    expect(d.tons, 0);
  });

  test('cooperative declarations take precedence over hub figures', () {
    final signal = DemandSignal(
      id: 's1',
      cooperativeId: 'coop',
      cropId: 'ampalaya',
      periodStart: DateTime(2026, 12, 16),
      periodEnd: DateTime(2027, 3, 15),
      demandTons: 100,
      buyerType: BuyerType.bagsakan,
    );
    final d = DemandFigure.resolve(
      cropId: 'ampalaya',
      signals: [signal],
      bagsakans: hubs,
      window: window,
    );
    expect(d.source, DemandSource.cooperative);
    expect(d.tons, closeTo(100, 1e-9));
  });

  test(
    'a cooperative declaration outside the window does not hide the hubs',
    () {
      final old = DemandSignal(
        id: 's2',
        cooperativeId: 'coop',
        cropId: 'ampalaya',
        periodStart: DateTime(2026, 1, 1),
        periodEnd: DateTime(2026, 3, 1),
        demandTons: 100,
        buyerType: BuyerType.bagsakan,
      );
      final d = DemandFigure.resolve(
        cropId: 'ampalaya',
        signals: [old],
        bagsakans: hubs,
        window: window,
      );
      expect(d.source, DemandSource.bagsakan);
    },
  );
}
