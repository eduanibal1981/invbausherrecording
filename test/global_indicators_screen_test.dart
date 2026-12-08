import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:invbausherrecording/investigations/bloodweek/clinical_indicator_optimized_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final rules = {
    'hb_dropping': (10, 'below_dropped'),
    'ca_high': (2.6, 'at_or_above'),
    'ca_low': (2.1, 'below'),
    'po4_rising': (1.8, 'above_rose'),
    'urr_dropping': (65, 'at_or_below_dropped'),
    'ktv_dropping': (1.2, 'at_or_below_not_rising'),
    'pth_rising': (59, 'above_rose'),
    'ocm_ktv_dropping': (1.2, 'at_or_below_not_rising'),
  };
  late bool canEdit;
  late num hbThreshold;
  late String? vascularAccess;
  late int updates;

  http.Response jsonResponse(http.Request request, Object data) =>
      http.Response(
        jsonEncode(data),
        200,
        headers: {'content-type': 'application/json'},
        request: request,
      );

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://example.test',
      anonKey: 'test-key',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
      httpClient: MockClient((request) async {
        if (request.url.path.endsWith('/rpc/get_global_indicators')) {
          vascularAccess =
              jsonDecode(request.body)['p_vascular_access'] as String?;
          return jsonResponse(request, [
            for (final rule in rules.entries)
              {
                'indicator_key': rule.key,
                'threshold':
                    '${rule.key == 'hb_dropping' ? hbThreshold : rule.value.$1}',
                'comparison': rule.value.$2,
                'total_active': 4,
                'tested_count': 2,
                'affected_patients': [
                  if (rule.key == 'hb_dropping' && hbThreshold > 8)
                    {'pcid': 1, 'name': 'Fixture Patient'},
                ],
                'can_edit_thresholds': canEdit,
              },
          ]);
        }
        expect(request.method, 'PATCH');
        expect(request.url.path, '/rest/v1/global_indicator_thresholds');
        expect(request.url.queryParameters['indicator_key'], 'eq.hb_dropping');
        expect(request.url.queryParameters['threshold'], 'eq.$hbThreshold');
        updates++;
        hbThreshold = jsonDecode(request.body)['threshold'] as num;
        return jsonResponse(request, {'threshold': hbThreshold});
      }),
    );
  });

  setUp(() {
    canEdit = false;
    hbThreshold = 10;
    vascularAccess = null;
    updates = 0;
  });

  tearDownAll(() => Supabase.instance.dispose());

  testWidgets(
    'Global results show the active denominator and filter by access',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: ClinicalIndicatorOptimizedScreen.global()),
      );
      await tester.pumpAndSettle();
      expect(find.text('Global Indicators'), findsOneWidget);
      final affected = find.text('25.0%');
      final remaining = find.text('Rest 75.0%');
      expect(affected, findsOneWidget);
      expect(remaining, findsOneWidget);
      expect(
        tester.getTopLeft(remaining).dy,
        greaterThan(tester.getBottomLeft(affected).dy),
      );
      expect(find.byTooltip('Edit indicator thresholds'), findsNothing);
      expect(vascularAccess, isNull);

      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('AVF').last);
      await tester.pumpAndSettle();
      expect(vascularAccess, 'AVF');
    },
  );

  testWidgets('Administrators can save a threshold and refresh the results', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    canEdit = true;
    await tester.pumpWidget(
      const MaterialApp(home: ClinicalIndicatorOptimizedScreen.global()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit indicator thresholds'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(SimpleDialogOption, 'HB < 10 & Dropped'),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '7');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(updates, 1);
    expect(hbThreshold, 7);
    expect(find.text('25.0%'), findsNothing);
    final hbCard = find.ancestor(
      of: find.textContaining('HB < 7'),
      matching: find.byType(Card),
    );
    expect(
      find.descendant(of: hbCard, matching: find.text('Rest 100.0%')),
      findsOneWidget,
    );
  });
}
