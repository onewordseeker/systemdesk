import 'package:flutter/material.dart';
import 'package:flutter_hbb/screens/sd_cm_cards.dart' show kSdCmEdgePad;
import 'package:flutter_hbb/screens/sd_cm_window.dart';
import 'package:flutter_hbb/screens/sd_host_in_use.dart';
import 'package:flutter_test/flutter_test.dart';

// The host window in the new look: which window a set of connections asks for, a card that never overflows ("bottom overflowed by 1 pixel"), and the notice
// the controller sees while the person at the controlled computer uses the mouse.
Future<void> _show(WidgetTester tester, Widget child, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: SizedBox(width: size.width, height: size.height, child: child))));
  await tester.pump();
}

Widget _block(double h, Key key) => SizedBox(key: key, height: h, child: const ColoredBox(color: Colors.amber));

void main() {
  tearDown(() {
    sdCmCompact = false;
    sdCmMulti = false;
  });

  group('which window', () {
    test('a request alone (nothing accepted yet) is the big card in the middle of the screen', () {
      expect(sdCmShouldBeCompact([false]), isFalse);
      expect(sdCmShouldBeCompact([false, false]), isFalse);
      sdCmCompact = false;
      expect(sdCmAlignment, Alignment.center);
      expect(sdCmSize(chatOpen: false), kSdCmRequestSize);
    });

    test('a request that comes while a connection is going does not take the screen: the small window stays where it is', () {
      expect(sdCmShouldBeCompact([true, false]), isTrue);
      expect(sdCmShouldBeCompact([false, true]), isTrue);
    });

    test('as soon as one connection is accepted it is the small window at the bottom right', () {
      expect(sdCmShouldBeCompact([true]), isTrue);
      expect(sdCmShouldBeCompact([true, true]), isTrue);
      sdCmCompact = true;
      expect(sdCmAlignment, Alignment.bottomRight);
      expect(sdCmSize(chatOpen: false), kSdCmCompactSize);
      expect(sdCmSize(chatOpen: true), kSdCmCompactChatSize);
    });

    test('with more than one computer in it the window has room for the strip of tabs, and keeps its width', () {
      sdCmCompact = true;
      sdCmMulti = true;
      expect(sdCmSize(chatOpen: false), Size(kSdCmCompactSize.width, kSdCmCompactSize.height + kSdCmMultiRoom));
      expect(sdCmSize(chatOpen: true), Size(kSdCmCompactChatSize.width, kSdCmCompactChatSize.height + kSdCmMultiRoom));
      sdCmCompact = false;
      expect(sdCmSize(chatOpen: false), Size(kSdCmRequestSize.width, kSdCmRequestSize.height + kSdCmMultiRoom), reason: 'two requests, none accepted: still the card in the middle, with its strip');
      sdCmMulti = false;
      expect(sdCmSize(chatOpen: false), kSdCmRequestSize);
    });

    test('no connection: nothing asks for the small window', () {
      expect(sdCmShouldBeCompact(const []), isFalse);
    });

    test('the small window is narrower than the card, and its chat opens as wide again', () {
      expect(kSdCmCompactSize.width, lessThan(kSdCmRequestSize.width));
      expect(kSdCmCompactChatSize.width, kSdCmCompactSize.width * 2, reason: 'the chat page is as wide as the window; the layout splits them evenly');
    });
  });

  group('the card never overflows', () {
    testWidgets('with room to spare the buttons sit at the bottom', (tester) async {
      await _show(tester, SdPinnedBottomScroll(top: _block(100, const Key('top')), bottom: _block(50, const Key('bottom'))), const Size(400, 300));
      expect(tester.takeException(), isNull);
      expect(tester.getRect(find.byKey(const Key('top'))).top, 0);
      expect(tester.getRect(find.byKey(const Key('bottom'))).bottom, 300, reason: 'pinned to the bottom');
    });

    testWidgets('one pixel too much scrolls instead of showing the overflow stripe', (tester) async {
      await _show(tester, SdPinnedBottomScroll(top: _block(250, const Key('top')), bottom: _block(51, const Key('bottom'))), const Size(400, 300));
      expect(tester.takeException(), isNull, reason: 'no "bottom overflowed by 1.00 pixels"');
      expect(tester.getRect(find.byKey(const Key('top'))).top, 0);
      await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -40));
      await tester.pump();
      expect(tester.getRect(find.byKey(const Key('bottom'))).bottom, 300, reason: 'scrolled to the end, the last button is fully there');
    });

    testWidgets('far too much content scrolls too', (tester) async {
      await _show(tester, SdPinnedBottomScroll(top: _block(700, const Key('top')), bottom: _block(120, const Key('bottom'))), const Size(400, 300));
      expect(tester.takeException(), isNull);
    });
  });

  group('the window is as high as its content', () {
    // a window of 490 with a 40 pixel title bar gives its card 450
    double? fit({double window = 490, double room = 450, required double need, double min = 490, double max = 900}) =>
        sdCmFitHeight(windowHeight: window, room: room, need: need, minHeight: min, maxHeight: max);

    test('what fits already leaves the window as it is', () {
      expect(fit(need: 450), isNull);
      expect(fit(need: 300), isNull, reason: 'never lower than the size it is made at');
    });

    test('more content makes it higher by exactly as much', () {
      expect(fit(need: 500), 540);
      expect(fit(need: 500.4), 541, reason: 'whole pixels, rounded up so the last button is never cut');
    });

    test('less content brings it back to the size it is made at, not below', () {
      expect(fit(window: 540, room: 500, need: 450), 490);
      expect(fit(window: 540, room: 500, need: 200), 490);
    });

    group('no fixed height: the content decides', () {
      // a window of 540 whose card is given 500 (the title bar and the strip of tabs take the other 40)
      double? tight({double window = 540, double room = 500, required double need, double max = 900}) =>
          sdCmFitHeight(windowHeight: window, room: room, need: need, minHeight: sdCmMinHeight(chatOpen: false), maxHeight: max);

      test('fewer tiles or a closed banner shrink the window to exactly what is left', () {
        expect(tight(need: 360), 400, reason: '540 - 500 + 360');
        expect(tight(need: 300), 340);
      });

      test('more tiles or a new section grow it to exactly what is needed, from the same corner', () {
        expect(tight(window: 400, room: 360, need: 420), 460);
        expect(tight(window: 400, room: 360, need: 500), 540);
      });

      test('it never gets lower than the floor, with the chat open the floor is higher', () {
        expect(tight(need: 60), kSdCmMinHeight);
        expect(sdCmMinHeight(chatOpen: true), kSdCmChatMinHeight);
        expect(kSdCmChatMinHeight, greaterThan(kSdCmMinHeight));
        expect(sdCmFitHeight(windowHeight: 540, room: 500, need: 60, minHeight: sdCmMinHeight(chatOpen: true), maxHeight: 900), kSdCmChatMinHeight);
      });

      test('it stops at the edge of the usable screen, with the same gap above as below, and only then', () {
        expect(sdCmMaxHeight(800), 800 - 2 * kSdCmDockMargin);
        expect(tight(need: 2000, max: sdCmMaxHeight(800)), 776, reason: 'the card scrolls from here');
        expect(tight(need: 700, max: sdCmMaxHeight(800)), 740, reason: 'what fits is not capped');
      });

      test('once it is the size its content needs, asking again changes nothing', () {
        final first = tight(need: 360)!;
        // the card is given as much more (or less) room as the window changed
        expect(tight(window: first, room: 500 + (first - 540), need: 360), isNull);
      });

      test('the room above the first card and below the last button is the same', () {
        expect(kSdCmEdgePad, 16);
      });
    });

    group('every card says what it needs, the one on view decides', () {
      test('a card that has not spoken is not known', () {
        final n = SdCmNeeds();
        expect(n.of('1'), isNull);
        expect(n.of(null), isNull);
      });

      test('the need of each card is kept, with the room the cards have now', () {
        final n = SdCmNeeds();
        n.report('1', 480, 460);
        n.report('2', 300, 460);
        expect(n.of('1'), (need: 480.0, room: 460.0));
        expect(n.of('2'), (need: 300.0, room: 460.0));
      });

      test('the room follows the window: a later report has the room of now', () {
        final n = SdCmNeeds();
        n.report('1', 480, 460);
        n.report('2', 300, 400);
        expect(n.of('1')!.room, 400);
      });

      test('a forgotten card is not known any more', () {
        final n = SdCmNeeds();
        n.report('1', 480, 460);
        n.forget('1');
        expect(n.of('1'), isNull);
      });
    });

    test('never higher than the screen has room for: the card scrolls instead', () {
      expect(fit(need: 2000, max: 800), 800);
      expect(fit(need: 2000, max: 400), isNull, reason: 'a screen lower than the window: the window keeps its size');
    });

    test('asking again for what it has now changes nothing (no endless resizing)', () {
      final first = fit(need: 520.3)!;
      // the window is first high, the card was given as much more room
      expect(fit(window: first, room: 450 + (first - 490), need: 520.3), isNull);
    });

    testWidgets('the card tells how much room its parts need and how much it was given', (tester) async {
      final seen = <(double, double)>[];
      await _show(tester, SdPinnedBottomScroll(top: _block(250, const Key('top')), bottom: _block(51, const Key('bottom')), onNeed: (n, r) => seen.add((n, r))), const Size(400, 300));
      await tester.pump();
      expect(seen, isNotEmpty);
      expect(seen.last, (301.0, 300.0));
    });

    testWidgets('and tells again when what it shows grows', (tester) async {
      final top = ValueNotifier<double>(100);
      final seen = <(double, double)>[];
      await _show(
          tester,
          ValueListenableBuilder<double>(
            valueListenable: top,
            builder: (_, h, __) => SdPinnedBottomScroll(top: _block(h, const Key('top')), bottom: _block(50, const Key('bottom')), onNeed: (n, r) => seen.add((n, r))),
          ),
          const Size(400, 300));
      await tester.pump();
      expect(seen.last.$1, 150);
      top.value = 260;
      await tester.pump();
      await tester.pump();
      expect(seen.last.$1, 310);
    });

    testWidgets('with no listener nothing is reported and the card is as before', (tester) async {
      await _show(tester, SdPinnedBottomScroll(top: _block(100, const Key('top')), bottom: _block(50, const Key('bottom'))), const Size(400, 300));
      expect(tester.takeException(), isNull);
      expect(tester.getRect(find.byKey(const Key('bottom'))).bottom, 300);
    });

    testWidgets('once the window has grown to what is asked, nothing scrolls and the last button is in view', (tester) async {
      Widget card(void Function(double, double)? onNeed) => SdPinnedBottomScroll(top: _block(280, const Key('top')), bottom: _block(120, const Key('bottom')), onNeed: onNeed);
      double? need, room;
      await _show(tester, card((n, r) {
        need = n;
        room = r;
      }), const Size(400, 350));
      await tester.pump();
      final target = sdCmFitHeight(windowHeight: 390, room: room!, need: need!, minHeight: 390, maxHeight: 900)!;
      // the window is the target high (the title bar takes 40 of it)
      await _show(tester, card(null), Size(400, target - 40));
      expect(tester.state<ScrollableState>(find.byType(Scrollable)).position.maxScrollExtent, 0);
      expect(tester.getRect(find.byKey(const Key('bottom'))).bottom, target - 40);
    });
  });

  group('one pointer while paused', () {
    test('our own pointer is hidden while the host has the mouse, so only their arrow is on the picture', () {
      expect(sdHidePointerWhilePaused(hostInUse: true, keyboard: true), isTrue);
    });

    test('nothing is hidden when they are not using it', () {
      expect(sdHidePointerWhilePaused(hostInUse: false, keyboard: true), isFalse);
    });

    test('a view-only session keeps its "not allowed" sign: it is never allowed, whoever is at the computer', () {
      expect(sdHidePointerWhilePaused(hostInUse: true, keyboard: false), isFalse);
      expect(sdHidePointerWhilePaused(hostInUse: false, keyboard: false), isFalse);
    });
  });

  group('input not allowed', () {
    testWidgets('the notice says what is going on while the person at the computer uses the mouse', (tester) async {
      await _show(tester, Center(child: sdHostInUseNotice(true, tr: (s) => s)), const Size(600, 200));
      expect(find.text('Input not allowed: the person at this computer is using the mouse'), findsOneWidget);
    });

    testWidgets('and is gone when they stop', (tester) async {
      await _show(tester, Center(child: sdHostInUseNotice(false, tr: (s) => s)), const Size(600, 200));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('Input not allowed'), findsNothing);
    });
  });
}
