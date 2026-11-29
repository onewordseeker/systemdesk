import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/screens/sd_session_chips.dart';
import 'package:flutter_test/flutter_test.dart';

// The pill that says how the open computer is connected and how fast: it is in the top bar of the session window, no longer over the other
// computer's screen (where the host window of that computer docks, and its Disconnect button was covered).

Future<void> _font(String family, List<String> files, String dir) async {
  final loader = FontLoader(family);
  for (final f in files) {
    loader.addFont(Future.value(ByteData.view(Uint8List.fromList(File('$dir$f').readAsBytesSync()).buffer)));
  }
  await loader.load();
}

Widget _bar(Widget child) => MaterialApp(
      theme: ThemeData(fontFamily: 'Inter', brightness: Brightness.dark),
      home: Scaffold(body: Container(height: 40, color: const Color(0xFF1A1812), alignment: Alignment.centerRight, child: child)),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => _font('Inter', ['Inter-Regular.ttf', 'Inter-Medium.ttf', 'Inter-SemiBold.ttf', 'Inter-Bold.ttf'], 'assets/fonts/'));

  testWidgets('says how it is connected, how fast, and that it is encrypted', (tester) async {
    await tester.pumpWidget(_bar(const SdLinkPillView(direct: false, secure: true, delay: '106')));
    expect(find.text('Relay · 106 ms · Encrypted'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a direct connection says so, and an unsafe one says that too', (tester) async {
    await tester.pumpWidget(_bar(const SdLinkPillView(direct: true, secure: false, delay: '14')));
    expect(find.text('Direct · 14 ms · Not encrypted'), findsOneWidget);
  });

  testWidgets('before the first time is measured there is no "ms" and no empty gap', (tester) async {
    await tester.pumpWidget(_bar(const SdLinkPillView(direct: false, secure: true)));
    expect(find.text('Relay · Encrypted'), findsOneWidget);
    await tester.pumpWidget(_bar(const SdLinkPillView(direct: false, secure: true, delay: '')));
    expect(find.text('Relay · Encrypted'), findsOneWidget);
  });

  testWidgets('in a narrow window it keeps the way and the time and leaves "Encrypted" out', (tester) async {
    await tester.pumpWidget(_bar(const SdLinkPillView(direct: false, secure: true, delay: '106', full: false)));
    expect(find.text('Relay · 106 ms'), findsOneWidget);
  });

  testWidgets('it takes no click, so the bar below it keeps them', (tester) async {
    var taps = 0;
    await tester.pumpWidget(_bar(Stack(children: [
      Positioned.fill(child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => taps++)),
      const Align(alignment: Alignment.centerRight, child: SdLinkPillView(direct: false, secure: true, delay: '106')),
    ])));
    await tester.tap(find.byKey(const ValueKey('sd-link-pill')), warnIfMissed: false);
    expect(taps, 1);
  });

  testWidgets('the pill is not taller than the bar it sits in', (tester) async {
    await tester.pumpWidget(_bar(const SdLinkPillView(direct: false, secure: true, delay: '106')));
    expect(tester.getSize(find.byKey(const ValueKey('sd-link-pill'))).height, lessThan(40));
  });

  test('the session page no longer draws a pill over the other computer, and the remote window carries it in its bar', () {
    final page = File('lib/desktop/pages/remote_page.dart').readAsStringSync();
    final tabs = File('lib/desktop/pages/remote_tab_page.dart').readAsStringSync();
    expect(page.contains('SdSessionChips'), isFalse);
    expect(tabs.contains('SdLinkPill('), isTrue);
  });
}
