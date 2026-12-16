import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nmos_ui/nmos_ui.dart';

import 'package:display/strings.dart';

void main() {
  testWidgets('SignalSurface shows NO SIGNAL for an inactive receiver', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNmosTheme(Brightness.dark),
        home: const Scaffold(
          body: SizedBox(
            width: 320,
            height: 180,
            child: SignalSurface(
              title: 'Display 1',
              subtitle: 'No Sender assigned',
              playing: false,
              noSignal: true,
              statusLabel: 'NO SIGNAL',
            ),
          ),
        ),
      ),
    );
    expect(find.text('NO SIGNAL'), findsNWidgets(2));
    expect(find.text('Display 1'), findsOneWidget);
  });

  test('DisplayStrings provides English, Chinese and Korean defaults', () {
    expect(DisplayStrings('en').t('tab_displays'), 'Displays');
    expect(DisplayStrings('zh').t('tab_displays'), isNotEmpty);
    expect(DisplayStrings('ko').t('tab_displays'), isNotEmpty);
    expect(DisplayStrings('fr').t('icon_fallback'), 'icon_fallback');
  });
}
