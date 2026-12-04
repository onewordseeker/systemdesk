import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/screens/sd_uninstall_page.dart';
import 'package:flutter_hbb/screens/sd_window_size.dart';
import 'package:flutter_test/flutter_test.dart';

// The uninstall window: Confirm -> Configuration -> Removing -> Finish, and what it asks of the app.

class _Fake implements SdUninstallBackend {
  final List<bool> started = [];
  String startAnswer = 'running';
  List<String> statuses = ['running'];

  @override
  Future<String> start(bool deleteConfig) async {
    started.add(deleteConfig);
    return startAnswer;
  }

  @override
  Future<String> status() async => statuses.length > 1 ? statuses.removeAt(0) : statuses.first;
}

Future<void> _font(String family, List<String> files, String dir) async {
  final loader = FontLoader(family);
  for (final f in files) {
    loader.addFont(Future.value(ByteData.view(Uint8List.fromList(File('$dir$f').readAsBytesSync()).buffer)));
  }
  await loader.load();
}

Widget _app(Widget child, {Brightness brightness = Brightness.light}) =>
    MaterialApp(debugShowCheckedModeBanner: false, theme: ThemeData(brightness: brightness, fontFamily: 'Inter'), home: child);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final root = Platform.environment['FLUTTER_ROOT'] ?? 'C:/dev/flutter';
    await _font('Roboto', ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf'], '$root/bin/cache/artifacts/material_fonts/');
    await _font('Inter', ['Inter-Regular.ttf', 'Inter-Medium.ttf', 'Inter-SemiBold.ttf', 'Inter-Bold.ttf'], 'assets/fonts/');
  });

  Future<_Fake> open(WidgetTester tester, {VoidCallback? onFinish, VoidCallback? onClose, Brightness brightness = Brightness.light, Size size = const Size(1146, 848)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final fake = _Fake();
    await tester.pumpWidget(_app(
      SdUninstallWizard(backend: fake, onFinish: onFinish, onClose: onClose, tick: const Duration(milliseconds: 10), settle: const Duration(milliseconds: 10)),
      brightness: brightness,
    ));
    await tester.pump(const Duration(milliseconds: 400));
    return fake;
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('starts by asking whether to uninstall, with Cancel and Next only', (tester) async {
    await open(tester);
    expect(find.text('Uninstall SystemDesk?'), findsOneWidget);
    expect(find.text('Open remote sessions end'), findsOneWidget);
    expect(find.byKey(const ValueKey('sd-uninstall-cancel')), findsOneWidget);
    expect(find.byKey(const ValueKey('sd-uninstall-next')), findsOneWidget);
    expect(find.byKey(const ValueKey('sd-uninstall-go')), findsNothing);
    expect(find.byKey(const ValueKey('sd-uninstall-finish')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the four steps are on the step bar', (tester) async {
    await open(tester);
    for (final label in ['Confirm', 'Configuration', 'Removing', 'Finish']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
  });

  testWidgets('Cancel and the close button of the title bar close the window', (tester) async {
    var closed = 0;
    await open(tester, onClose: () => closed++);
    await tap(tester, 'sd-uninstall-cancel');
    await tap(tester, 'sd-uninstall-x');
    expect(closed, 2);
  });

  testWidgets('Next shows the configuration question: kept unless the box is ticked, and Back returns', (tester) async {
    await open(tester);
    await tap(tester, 'sd-uninstall-next');
    expect(find.text('Your configuration'), findsOneWidget);
    expect(find.text('KEPT'), findsOneWidget);
    expect(find.text('WILL BE DELETED'), findsNothing);
    for (final tile in ['ID and alias', 'Preferences', 'Address book, history', 'Unattended access']) {
      expect(find.text(tile), findsOneWidget, reason: tile);
    }
    expect(find.text('This computer stays registered to your account either way.'), findsOneWidget);
    await tap(tester, 'sd-uninstall-delete-config');
    expect(find.text('WILL BE DELETED'), findsOneWidget);
    expect(find.text('KEPT'), findsNothing);
    await tap(tester, 'sd-uninstall-delete-config');
    expect(find.text('KEPT'), findsOneWidget);
    await tap(tester, 'sd-uninstall-back');
    expect(find.text('Uninstall SystemDesk?'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Uninstall with the box not ticked keeps the configuration, shows the progress and ends on Finish', (tester) async {
    var finished = 0;
    final fake = await open(tester, onFinish: () => finished++);
    await tap(tester, 'sd-uninstall-next');
    fake.statuses = ['running'];
    await tap(tester, 'sd-uninstall-go');
    expect(fake.started, [false]);
    expect(find.text('Removing SystemDesk…'), findsOneWidget);
    expect(find.byKey(const ValueKey('sd-uninstall-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('sd-uninstall-next')), findsNothing, reason: 'no buttons while it removes');
    expect(find.byKey(const ValueKey('sd-uninstall-finish')), findsNothing);
    fake.statuses = ['done'];
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('SystemDesk was removed'), findsOneWidget);
    expect(find.text('Your configuration was kept.'), findsOneWidget);
    await tap(tester, 'sd-uninstall-finish');
    expect(finished, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Uninstall with the box ticked asks to delete the configuration and says so at the end', (tester) async {
    final fake = await open(tester);
    await tap(tester, 'sd-uninstall-next');
    await tap(tester, 'sd-uninstall-delete-config');
    fake.statuses = ['done'];
    await tap(tester, 'sd-uninstall-go');
    expect(fake.started, [true]);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Your configuration was deleted.'), findsOneWidget);
  });

  testWidgets('when the removal cannot start the window says so and offers Close and Try again', (tester) async {
    final fake = await open(tester);
    fake.startAnswer = 'error:The operation was canceled by the user';
    await tap(tester, 'sd-uninstall-next');
    await tap(tester, 'sd-uninstall-go');
    expect(find.text('SystemDesk could not be removed'), findsOneWidget);
    expect(find.text('The operation was canceled by the user'), findsOneWidget);
    expect(find.byKey(const ValueKey('sd-uninstall-close')), findsOneWidget);
    fake.startAnswer = 'running';
    fake.statuses = ['done'];
    await tap(tester, 'sd-uninstall-retry');
    expect(fake.started.length, 2);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('SystemDesk was removed'), findsOneWidget);
  });

  testWidgets('an error that arrives while it removes shows the same failure', (tester) async {
    final fake = await open(tester);
    fake.statuses = ['running', 'error:uninstall failed with elevated exit code 1'];
    await tap(tester, 'sd-uninstall-next');
    await tap(tester, 'sd-uninstall-go');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('SystemDesk could not be removed'), findsOneWidget);
  });

  test('the window is as big as the app opens: 1146 x 848, or all of a smaller screen', () {
    expect(sdOpeningWindowSizeFor(const Size(1920, 1040)), const Size(1146, 848));
    expect(sdOpeningWindowSizeFor(const Size(1366, 728)), const Size(1146, 728));
    expect(sdOpeningWindowSizeFor(const Size(1280, 680)), const Size(1146, 680));
  });

  testWidgets('the steps stand beside the page, from the first to the last', (tester) async {
    await open(tester);
    final rail = tester.getRect(find.byKey(const ValueKey('sd-uninstall-rail')));
    expect(rail.left, 0);
    expect(tester.getTopLeft(find.text('Uninstall SystemDesk?')).dx, greaterThan(rail.right));
    var above = 0.0;
    for (final label in ['Confirm', 'Configuration', 'Removing', 'Finish']) {
      final at = tester.getTopLeft(find.text(label));
      expect(at.dx, lessThan(rail.right), reason: label);
      expect(at.dy, greaterThan(above), reason: label);
      above = at.dy;
    }
    expect(find.text('Step 1 of 4'), findsOneWidget);
    await tap(tester, 'sd-uninstall-next');
    expect(find.text('Step 2 of 4'), findsOneWidget);
  });

  testWidgets('the window cannot be closed from its title bar while it removes', (tester) async {
    var closed = 0;
    final fake = await open(tester, onClose: () => closed++);
    await tap(tester, 'sd-uninstall-next');
    fake.statuses = ['running'];
    await tap(tester, 'sd-uninstall-go');
    await tap(tester, 'sd-uninstall-x');
    expect(closed, 0);
    expect(find.text('Step 3 of 4'), findsOneWidget);
    fake.statuses = ['done'];
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Step 4 of 4'), findsOneWidget);
    await tap(tester, 'sd-uninstall-x');
    expect(closed, 1);
  });

  for (final size in const [Size(1146, 680), Size(1015, 600)]) {
    testWidgets('every step fits or scrolls on a screen that only allows ${size.width.round()} x ${size.height.round()}', (tester) async {
      final fake = await open(tester, size: size);
      expect(tester.takeException(), isNull);
      await tap(tester, 'sd-uninstall-next');
      await tap(tester, 'sd-uninstall-delete-config');
      expect(tester.takeException(), isNull);
      fake.startAnswer = 'error:The operation was canceled by the user';
      await tap(tester, 'sd-uninstall-go');
      expect(tester.takeException(), isNull);
      fake.startAnswer = 'running';
      fake.statuses = ['running'];
      await tap(tester, 'sd-uninstall-retry');
      expect(tester.takeException(), isNull);
      fake.statuses = ['done'];
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('sd-uninstall-finish')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('it draws without a layout error in the dark theme at every step', (tester) async {
    final fake = await open(tester, brightness: Brightness.dark);
    expect(tester.takeException(), isNull);
    await tap(tester, 'sd-uninstall-next');
    await tap(tester, 'sd-uninstall-delete-config');
    expect(tester.takeException(), isNull);
    fake.statuses = ['running'];
    await tap(tester, 'sd-uninstall-go');
    expect(tester.takeException(), isNull);
    fake.statuses = ['done'];
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
  });
}
