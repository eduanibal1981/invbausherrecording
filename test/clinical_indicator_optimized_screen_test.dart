import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:invbausherrecording/investigations/bloodweek/clinical_indicator_optimized_screen.dart';

void main() {
  testWidgets('Clinical indicator filters fit on a narrow phone', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      const MaterialApp(home: ClinicalIndicatorOptimizedScreen()),
    );
    expect(tester.takeException(), isNull);

    final filters = find.byType(DropdownButtonFormField<String>);
    final month = filters.at(0);
    final vascularAccess = filters.at(1);

    await tester.tap(month);
    await tester.pumpAndSettle();
    await tester.tap(find.text('September').last);
    await tester.pumpAndSettle();
    expect(tester.state<FormFieldState<String>>(month).value, 'September');
    expect(tester.takeException(), isNull);

    await tester.tap(vascularAccess);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Perm. Cath').last);
    await tester.pumpAndSettle();
    expect(
      tester.state<FormFieldState<String>>(vascularAccess).value,
      'Perm. Cath',
    );
    expect(tester.takeException(), isNull);
  });
}
