import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/screens/sd_end_dialogs.dart';
import 'package:flutter_hbb/screens/sd_look.dart';
import 'package:flutter_test/flutter_test.dart';

// PICTURES of the card the person sees when the address they typed does not exist (light and dark), drawn from the real widget.
final _out = Directory(Platform.environment['PREVIEW_DIR'] ?? 'build/previews');

Future<void> _font(String family, List<(String, int)> files, String dir) async {
  final loader = FontLoader(family);
  for (final f in files) {
    loader.addFont(Future.value(ByteData.view(Uint8List.fromList(File('$dir${f.$1}').readAsBytesSync()).buffer)));
  }
  await loader.load();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final root = Platform.environment['FLUTTER_ROOT'] ?? 'C:/dev/flutter';
    await _font('Roboto', [('roboto-regular.ttf', 400), ('roboto-medium.ttf', 500), ('roboto-bold.ttf', 700)], '$root/bin/cache/artifacts/material_fonts/');
    await _font('MaterialIcons', [('materialicons-regular.otf', 400)], '$root/bin/cache/artifacts/material_fonts/');
    await _font('Inter', [('Inter-Regular.ttf', 400), ('Inter-Medium.ttf', 500), ('Inter-SemiBold.ttf', 600), ('Inter-Bold.ttf', 700)], 'assets/fonts/');
  });
  tearDown(() => SdLook.debugEnabled = null);

  for (final brightness in Brightness.values) {
    testWidgets('picture address-not-found-${brightness.name}', (tester) async {
      tester.view.physicalSize = const Size(900, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      SdLook.debugEnabled = true;
      debugDisableShadows = false;
      final key = GlobalKey();
      await tester.pumpWidget(RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(brightness: brightness, fontFamily: 'Inter'),
          home: Scaffold(
            body: SdSessionEndDialog(kind: SdEndKind.notFound, name: '', peerId: '408 241 669', onReconnect: () {}, onClose: () {}),
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 500));
      final err = tester.takeException();
      final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 1.5));
      final data = await tester.runAsync(() => image!.toByteData(format: ui.ImageByteFormat.png));
      _out.createSync(recursive: true);
      File('${_out.path}/address-not-found-${brightness.name}.png').writeAsBytesSync(data!.buffer.asUint8List());
      debugDisableShadows = true;
      expect(err, isNull);
    });
  }
}
