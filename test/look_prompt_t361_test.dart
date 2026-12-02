// R755–R757 (t361u): crisp default look on phones, one-time "Valitse ulkoasu" prompt, look-only template use.
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:molaplan/dashboard/dash_templates.dart';
import 'package:molaplan/main.dart';
import 'package:molaplan/ui/app_scope.dart';
import 'package:molaplan/ui/dash_pages.dart';
import 'package:molaplan/ui/tile_grid.dart';
import 'package:molaplan/ui/theme.dart';

import 'phone_shots_t361_test.dart' show phoneState;

void main() {
  setUpAll(() async {
    await initializeDateFormatting('fi');
  });

  test('phone cards are compact (not near-square); tablets and desktops keep their cells', () {
    for (final w in [360.0, 412.0, 472.0, 599.0]) {
      final g = tileGridFor(w, 'normal');
      expect(g.cellH, lessThanOrEqualTo(116), reason: 'width $w');
      expect(g.cellH, greaterThanOrEqualTo(100));
    }
    final t = tileGridFor(900, 'normal');
    expect(t.cellH, closeTo((t.cell * 0.82).clamp(100.0, 190.0), 0.01));
  });

  test('the light theme is a crisp cool white, not a tinted beige', () {
    final cs = lightTheme.colorScheme;
    expect(cs.surfaceContainer, Colors.white);
    expect(cs.surface, const Color(0xFFF3F6FA));
  });

  test(
    'the prompt is offered once, only when no look has been chosen anywhere',
    () async {
      final st = await phoneState();
      expect(st.shouldOfferLookPrompt, isTrue);
      await st.setLookPromptDone();
      expect(st.shouldOfferLookPrompt, isFalse);
      expect(
        st.syncConfig().containsKey('lookPromptDone'),
        isFalse,
        reason: 'device-local',
      );
      final b = await phoneState();
      await b.setDefaultLook({});
      expect(
        b.shouldOfferLookPrompt,
        isFalse,
        reason: 'an explicit reset is a choice',
      );
      final c = await phoneState();
      await c.setDashboardStyle(c.config.dashboards.first, {
        'palette': 'ocean',
      });
      expect(c.shouldOfferLookPrompt, isFalse);
    },
  );

  testWidgets(
    'first start after the update: prompt → palette saved to the account, cards untouched, not shown again',
    (tester) async {
      tester.view.physicalSize = const Size(412, 892);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      lookPromptEnabled = true;
      addTearDown(() => lookPromptEnabled = false);
      final st = await phoneState();
      final tilesBefore = [
        for (final d in st.config.dashboards) d.tiles.length,
      ];
      await tester.pumpWidget(MolaplanApp(state: st));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.byKey(const ValueKey('look-prompt')), findsOneWidget);
      expect(find.text('Valitse ulkoasu'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('look-prompt-ocean')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(st.config.accountStyle['palette'], 'ocean');
      await tester.tap(find.byKey(const ValueKey('look-prompt-theme-light')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(st.themeChoice, 'light');
      await tester.tap(find.byKey(const ValueKey('look-prompt-done')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.byKey(const ValueKey('look-prompt')), findsNothing);
      expect([
        for (final d in st.config.dashboards) d.tiles.length,
      ], tilesBefore);
      expect(st.config.lookPromptDone, isTrue);
      expect(st.shouldOfferLookPrompt, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'template page: "use only the look" keeps the cards of the current room',
    (tester) async {
      tester.view.physicalSize = const Size(412, 892);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final st = await phoneState();
      final d = st.config.dashboards.first;
      final ids = [for (final t in d.tiles) t.id];
      await tester.pumpWidget(
        AppScope(
          state: st,
          child: MaterialApp(
            home: DashTemplatePage(
              template: dashTemplateById('night')!,
              target: d,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      final btn = find.byKey(const ValueKey('dash-template-look-only'));
      await tester.dragUntilVisible(
        btn,
        find.byType(ListView).last,
        const Offset(0, -80),
      );
      await tester.ensureVisible(btn);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(btn);
      await tester.pump(const Duration(milliseconds: 300));
      expect(d.style['palette'], isNotNull);
      expect([for (final t in d.tiles) t.id], ids);
      expect(st.config.dashboards.length, 2, reason: 'no room added');
    },
  );
}
