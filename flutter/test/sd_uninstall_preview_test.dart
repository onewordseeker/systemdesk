import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/screens/sd_uninstall_page.dart';
import 'package:flutter_test/flutter_test.dart';

// PICTURES of the uninstall window at each step (light and dark), drawn from the real widget.
final _out = Directory(Platform.environment['PREVIEW_DIR'] ?? 'build/previews');

class _Fake implements SdUninstallBackend {
  String statusNow = 'running';
  @override
  Future<String> start(bool deleteConfig) async => 'running';
  @override
  Future<String> status() async => statusNow;
}

Future<void> _font(String family, List<String> files, String dir) async {
  final loader = FontLoader(family);
  for (final f in files) {
    loader.addFont(Future.value(ByteData.view(Uint8List.fromList(File('$dir$f').readAsBytesSync()).buffer)));
  }
  await loader.load();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final root = Platform.environment['FLUTTER_ROOT'] ?? 'C:/dev/flutter';
    await _font('Roboto', ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf'], '$root/bin/cache/artifacts/material_fonts/');
    await _font('Inter', ['Inter-Regular.ttf', 'Inter-Medium.ttf', 'Inter-SemiBold.ttf', 'Inter-Bold.ttf'], 'assets/fonts/');
  });

  for (final brightness in Brightness.values) {
    testWidgets('pictures of the uninstall window ${brightness.name}', (tester) async {
      // the visible part of the app's window as it opens (1146 x 848 less its invisible frame)
      tester.view.physicalSize = const Size(1130, 840);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      final fake = _Fake();
      await tester.pumpWidget(RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(brightness: brightness, fontFamily: 'Inter'),
          home: SdUninstallWizard(backend: fake, onFinish: () {}, onClose: () {}, onMinimize: () {}, tick: const Duration(milliseconds: 100), settle: const Duration(milliseconds: 10)),
        ),
      ));

      Future<void> shot(String name) async {
        await tester.pump(const Duration(milliseconds: 500));
        final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 1));
        final data = await tester.runAsync(() => image!.toByteData(format: ui.ImageByteFormat.png));
        _out.createSync(recursive: true);
        File('${_out.path}/uninstall-$name-${brightness.name}.png').writeAsBytesSync(data!.buffer.asUint8List());
      }

      Future<void> tap(String k) async {
        await tester.tap(find.byKey(ValueKey(k)));
        await tester.pump(const Duration(milliseconds: 100));
      }

      await shot('1-confirm');
      await tap('sd-uninstall-next');
      await shot('2-keep');
      await tap('sd-uninstall-delete-config');
      await shot('2-delete');
      await tap('sd-uninstall-go');
      for (var i = 0; i < 14; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await shot('3-removing');
      fake.statusNow = 'done';
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await shot('4-finish');
      expect(tester.takeException(), isNull);
    });
  }
}
