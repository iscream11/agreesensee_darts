import 'dart:convert';
import 'dart:io';

import 'package:agrisense/core/cache/local_cache.dart';
import 'package:agrisense/core/config/app_config.dart';
import 'package:agrisense/core/logic/calamity_review.dart';
import 'package:agrisense/core/media/photo_service.dart';
import 'package:agrisense/core/theme/app_theme.dart';
import 'package:agrisense/data/agronomy_dataset.dart';
import 'package:agrisense/data/market_dataset.dart';
import 'package:agrisense/features/shared/calamity_review_screen.dart';
import 'package:agrisense/models/calamity_report.dart';
import 'package:agrisense/models/enums.dart';
import 'package:agrisense/providers/app_actions.dart';
import 'package:agrisense/providers/auth_controller.dart';
import 'package:agrisense/providers/core_providers.dart';
import 'package:agrisense/providers/data_providers.dart';
import 'package:agrisense/repositories/demo_seed.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Calamity verification (Objective 4): who may decide a report, what the
/// decision records, and the screens a technician and the MAO use to make it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CalamityReview rules', () {
    test('a technician opens, verifies or declines — never endorses', () {
      expect(
        CalamityReview.allowedNext(
            UserRole.technician, VerificationStatus.submitted),
        [VerificationStatus.underReview, VerificationStatus.declined],
      );
      expect(
        CalamityReview.allowedNext(
            UserRole.technician, VerificationStatus.underReview),
        [VerificationStatus.verified, VerificationStatus.declined],
      );
      for (final s in VerificationStatus.values) {
        expect(
            CalamityReview.allowedNext(UserRole.technician, s)
                .contains(VerificationStatus.endorsed),
            isFalse,
            reason: 'only the MAO endorses a subsidy');
      }
    });

    test('a decided report is reopened by the MAO only', () {
      for (final s in [
        VerificationStatus.verified,
        VerificationStatus.endorsed,
        VerificationStatus.declined,
      ]) {
        expect(CalamityReview.allowedNext(UserRole.baw, s), isEmpty);
        expect(CalamityReview.allowedNext(UserRole.mao, s), isNotEmpty);
      }
    });

    test('the MAO can endorse and cannot send a report back to "submitted"',
        () {
      final next = CalamityReview.allowedNext(
          UserRole.mao, VerificationStatus.verified);
      expect(next, contains(VerificationStatus.endorsed));
      expect(next, isNot(contains(VerificationStatus.submitted)));
      expect(next, isNot(contains(VerificationStatus.verified)));
    });

    test('farmers and cooperatives review nothing', () {
      for (final role in [UserRole.farmer, UserRole.cooperative]) {
        expect(CalamityReview.canReview(role), isFalse);
        expect(
            CalamityReview.allowedNext(role, VerificationStatus.submitted),
            isEmpty);
      }
    });

    test('only a decline needs a reason', () {
      expect(CalamityReview.requiresNote(VerificationStatus.declined), isTrue);
      expect(CalamityReview.requiresNote(VerificationStatus.verified), isFalse);
    });
  });

  group('CalamityReport', () {
    final base = CalamityReport(
      id: 'c1',
      farmerId: 'f1',
      barangay: 'Igpaho',
      type: CalamityType.flood,
      occurredOn: DateTime(2026, 7, 1),
      affectedAreaHa: 0.5,
      lossPercent: 40,
      status: VerificationStatus.submitted,
      photoUrls: const ['https://x/y.jpg'],
    );

    test('photos and the reviewer stamp survive a round trip', () {
      final reviewed = base.copyWith(
        status: VerificationStatus.verified,
        verifierNote: 'Field visit done',
        verifiedBy: 'tech-1',
        verifiedAt: DateTime.utc(2026, 7, 3, 4),
      );
      final back = CalamityReport.fromMap(reviewed.toMap());
      expect(back.photoUrls, ['https://x/y.jpg']);
      expect(back.verifiedBy, 'tech-1');
      expect(back.verifiedAt, DateTime.utc(2026, 7, 3, 4));
      expect(back.verifierNote, 'Field visit done');
    });

    test('a review keeps the photos', () {
      expect(base.copyWith(status: VerificationStatus.verified).photoUrls,
          base.photoUrls);
    });
  });

  group('PhotoRef', () {
    test('tells uploaded photos from ones still on the phone', () {
      expect(PhotoRef.isRemote('https://a.b/c.jpg'), isTrue);
      expect(PhotoRef.isLocal('/data/user/0/app/report_photos/x.jpg'), isTrue);
      expect(PhotoRef.isData('data:image/jpeg;base64,AAAA'), isTrue);
      expect(PhotoRef.anyPending(['https://a.b/c.jpg']), isFalse);
      expect(PhotoRef.anyPending(['https://a.b/c.jpg', '/tmp/x.jpg']), isTrue);
    });

    test('without a backend, photos are kept as taken', () async {
      final service = PhotoService();
      expect(await service.persist(['/tmp/a.jpg', 'https://a.b/c.jpg'],
              folder: 'calamity/f/r'),
          ['/tmp/a.jpg', 'https://a.b/c.jpg']);
    });
  });

  group('reviewing in the app (demo store)', () {
    late SharedPreferences prefs;
    late AgronomyDataset agronomy;
    late MarketDataset market;

    List<dynamic> asset(String name) =>
        jsonDecode(File('assets/data/$name.json').readAsStringSync()) as List;

    setUp(() async {
      AppConfig.hydrateFromEnv(url: '', anonKey: '');
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      await DemoSeed.ensureSeeded(LocalCache(prefs));
      agronomy = AgronomyDataset.fromJson(
        varieties: asset('crop_varieties'),
        stages: asset('crop_growth_stages'),
        schedule: asset('crop_activity_schedule'),
        suitability: asset('barangay_suitability'),
      );
      market = MarketDataset.fromJson(
        agronomics: asset('crop_agronomics'),
        costs: asset('production_costs'),
        prices: asset('market_prices_monthly'),
        demand: asset('demand_baselines'),
      );
    });

    ProviderContainer containerFor(String staffId) {
      LocalCache(prefs).writeObject('session_profile_id', {'id': staffId});
      final c = ProviderContainer(overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        agronomyDatasetProvider.overrideWithValue(agronomy),
        marketDatasetProvider.overrideWithValue(market),
      ]);
      addTearDown(c.dispose);
      return c;
    }

    Future<ProviderContainer> signedIn(String staffId) async {
      final c = containerFor(staffId);
      c.read(authControllerProvider);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(c.read(currentProfileProvider)?.id, staffId);
      return c;
    }

    test('a technician verifies a report and the decision is stamped',
        () async {
      final c = await signedIn(DemoSeed.technicianId);
      final actions = c.read(appActionsProvider);
      final report = (await c.read(allCalamitiesProvider.future))
          .firstWhere((r) => r.id == 'cal-1');
      expect(report.status, VerificationStatus.underReview);

      final saved = await actions.reviewCalamity(
          report, VerificationStatus.verified,
          note: 'Inspected: trellises down on the lower plot.');
      expect(saved.status, VerificationStatus.verified);
      expect(saved.verifiedBy, DemoSeed.technicianId);
      expect(saved.verifiedAt, isNotNull);
      expect(saved.verifierNote, contains('trellises'));

      final reread = (await c.read(allCalamitiesProvider.future))
          .firstWhere((r) => r.id == 'cal-1');
      expect(reread.status, VerificationStatus.verified);
    });

    test('a decline without a reason is refused', () async {
      final c = await signedIn(DemoSeed.technicianId);
      final report = (await c.read(allCalamitiesProvider.future)).first;
      await expectLater(
        c.read(appActionsProvider).reviewCalamity(
            report, VerificationStatus.declined,
            note: '   '),
        throwsA(isA<ArgumentError>()),
      );
      final unchanged = (await c.read(allCalamitiesProvider.future))
          .firstWhere((r) => r.id == report.id);
      expect(unchanged.status, report.status);
    });

    test('a technician cannot endorse; the MAO can', () async {
      final tech = await signedIn(DemoSeed.technicianId);
      final report = (await tech.read(allCalamitiesProvider.future)).first;
      await expectLater(
        tech.read(appActionsProvider)
            .reviewCalamity(report, VerificationStatus.endorsed),
        throwsA(isA<StateError>()),
      );

      final mao = await signedIn(DemoSeed.maoId);
      final saved = await mao
          .read(appActionsProvider)
          .reviewCalamity(report, VerificationStatus.endorsed);
      expect(saved.status, VerificationStatus.endorsed);
      expect(saved.verifiedBy, DemoSeed.maoId);
    });

    test('a farmer cannot review', () async {
      final farmer = await signedIn(DemoSeed.juanId);
      final report = (await farmer.read(allCalamitiesProvider.future)).first;
      await expectLater(
        farmer.read(appActionsProvider)
            .reviewCalamity(report, VerificationStatus.verified),
        throwsA(isA<StateError>()),
      );
    });

    testWidgets('the queue lists open reports and the detail screen decides',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      // Real timers: the sign-in restore cannot run inside the test's fake clock.
      final c = (await tester.runAsync(() => signedIn(DemoSeed.technicianId)))!;
      await tester.pumpWidget(UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
            theme: AppTheme.light(), home: const CalamityReviewScreen()),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Needs review'), findsOneWidget);
      expect(find.text('35% loss'), findsOneWidget);

      await tester.tap(find.text('35% loss'));
      await tester.pumpAndSettle();
      // Under review → a technician may verify or decline. The buttons sit
      // below the details, so scroll to them.
      await tester.scrollUntilVisible(
          find.byKey(const ValueKey('calamity-action-verified')), 300);
      expect(find.byKey(const ValueKey('calamity-action-verified')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('calamity-action-endorsed')),
          findsNothing);

      // Declining needs a reason.
      await tester.tap(find.byKey(const ValueKey('calamity-action-declined')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('calamity-decision-confirm')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Say why'), findsOneWidget);

      // Verifying goes through and the queue no longer lists it as open.
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('calamity-action-verified')));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const ValueKey('calamity-decision-note')), 'Confirmed.');
      await tester.tap(find.byKey(const ValueKey('calamity-decision-confirm')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final after = (await tester.runAsync(() => c.read(allCalamitiesProvider.future)))!;
      expect(after.firstWhere((r) => r.id == 'cal-1').status,
          VerificationStatus.verified);
      expect(c.read(openCalamityCountProvider), 0);
    });

    testWidgets('the inbox card counts what is waiting', (tester) async {
      final c = (await tester.runAsync(() => signedIn(DemoSeed.maoId)))!;
      await tester.pumpWidget(UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: CalamityInboxCard()),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('calamity-open-count')), findsOneWidget);
      expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('calamity-open-count')))
              .data,
          '1');
    });
  });
}
