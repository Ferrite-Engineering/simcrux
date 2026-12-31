// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_ide_layout/crux_ide_layout.dart';
import 'package:crux_material/crux_material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/shared/widgets/simcrux_radio_row.dart';

enum _Choice { one, two }

Widget _wrap({
  required _Choice? value,
  required ValueChanged<_Choice?> onChanged,
}) => MaterialApp(
  home: Scaffold(
    body: RadioGroup<_Choice>(
      groupValue: value,
      onChanged: onChanged,
      child: const Column(
        children: [
          SimCruxRadioRow<_Choice>(value: _Choice.one, label: 'First'),
          SimCruxRadioRow<_Choice>(
            value: _Choice.two,
            label: 'Second',
            subtitle: 'Costs more',
          ),
        ],
      ),
    ),
  ),
);

void main() {
  testWidgets('a click on the label selects the row, as RadioListTile did', (
    tester,
  ) async {
    _Choice? chosen = _Choice.one;
    await tester.pumpWidget(
      _wrap(value: chosen, onChanged: (v) => chosen = v),
    );
    expect(find.byType(CruxRadio<_Choice>), findsNWidgets(2));

    await tester.tap(find.text('Second'));
    expect(chosen, _Choice.two);
  });

  testWidgets('the radio is named by the label and the subtitle, once', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(_wrap(value: _Choice.one, onChanged: (_) {}));
    expect(
      tester.getSemantics(find.byType(CruxRadio<_Choice>).first),
      matchesSemantics(
        label: 'First',
        isInMutuallyExclusiveGroup: true,
        hasCheckedState: true,
        isChecked: true,
        hasEnabledState: true,
        isEnabled: true,
        isFocusable: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );
    expect(find.bySemanticsLabel('Second. Costs more'), findsOneWidget);
    // The visible texts add no second node of their own.
    expect(find.bySemanticsLabel('Costs more'), findsNothing);
    handle.dispose();
  });
}
