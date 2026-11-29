import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/widgets/dialog.dart';
import 'package:flutter_hbb/services/license_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('a session start that the server refuses', () {
    test('the server\'s own code is kept', () {
      expect(sessionRefusalCode(403, {'code': 'DEVICE_INACTIVE'}), 'DEVICE_INACTIVE');
      expect(sessionRefusalCode(403, {'allowed': false, 'code': 'DAILY_LIMIT'}), 'DAILY_LIMIT');
    });

    test('"Device not registered" (a 404 without a code) is a device that has to register again', () {
      final code = sessionRefusalCode(404, {'error': 'Device not registered'});
      expect(code, 'DEVICE_NOT_FOUND');
      expect(sessionNeedsNewDeviceId(code), isTrue);
    });

    test('a deactivated device registers again too; a limit or a plain refusal does not', () {
      expect(sessionNeedsNewDeviceId('DEVICE_INACTIVE'), isTrue);
      expect(sessionNeedsNewDeviceId('DAILY_LIMIT'), isFalse);
      expect(sessionNeedsNewDeviceId('BLOCKED'), isFalse);
      expect(sessionNeedsNewDeviceId(sessionRefusalCode(403, {})), isFalse, reason: 'DENIED');
    });
  });

  group('the other computer went away without a goodbye', () {
    const raw = 'peer closed connection without sending TLS close_notify: https://docs.rs/rustls/latest/rustls/manual/_03_howto/index.html#unexpected-eof';

    test('the library\'s words are recognised, other errors are not', () {
      expect(isPeerClosedWithoutGoodbye(raw), isTrue);
      expect(isPeerClosedWithoutGoodbye('Remote desktop is offline'), isFalse);
      expect(isPeerClosedWithoutGoodbye('Closed manually by the peer'), isFalse);
    });

    test('the details line keeps the words and drops the web address', () {
      expect(peerClosedDetails(raw), 'peer closed connection without sending TLS close_notify');
      expect(peerClosedDetails('plain'), 'plain');
    });

    testWidgets('the countdown counts down to "Reconnecting..." and stops', (tester) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: SdReconnectCountdown(seconds: 2, tr: (s) => s))));
      expect(find.text('Reconnecting in 2 s'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Reconnecting in 1 s'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Reconnecting...'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('Reconnecting...'), findsOneWidget);
    });
  });
}
