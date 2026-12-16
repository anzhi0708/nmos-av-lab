import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nmos_ui/nmos_ui.dart';

void main() {
  testWidgets('SignalSurface shows NO SIGNAL when no signal is present', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNmosTheme(Brightness.dark),
        home: const Scaffold(
          body: SizedBox(
            width: 320,
            height: 180,
            child: SignalSurface(
              title: 'Display 1',
              subtitle: 'Sender A',
              playing: false,
              noSignal: true,
            ),
          ),
        ),
      ),
    );
    expect(find.text('NO SIGNAL'), findsOneWidget);
    expect(find.text('Display 1'), findsOneWidget);
  });

  testWidgets('InfoRow renders label and value', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: InfoRow(label: 'Key', value: 'Value'),
        ),
      ),
    );
    expect(find.text('Key'), findsOneWidget);
    expect(find.text('Value'), findsOneWidget);
  });

  testWidgets('StateBadge renders label', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: StateBadge(label: 'ONLINE', color: NmosColors.ok),
        ),
      ),
    );
    expect(find.text('ONLINE'), findsOneWidget);
  });
}
