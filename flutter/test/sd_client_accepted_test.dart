import 'package:flutter_hbb/models/server_model.dart' show Client;
import 'package:flutter_test/flutter_test.dart';

// A connection first comes as a request, shown with the profile and the permissions of the home screen. When a password lets it in, the second message
// says what it really got: the host window has to take that, or it shows "Profile: Default" and the tiles of Default for a Full Access session.

Client _client({required bool all, String profile = ''}) {
  final c = Client(7, false, false, false, 'Info', 'InfoDesk', all, all, all);
  c.file = all;
  c.restart = all;
  c.recording = all;
  c.blockInput = all;
  c.privacyMode = all;
  c.sdProfile = profile;
  return c;
}

void main() {
  group('a request that a password lets in', () {
    test('takes the profile and every permission of the message that let it in', () {
      final request = _client(all: false, profile: 'Default')..keyboard = true..clipboard = true..file = true..audio = true;
      final accepted = _client(all: true, profile: 'Full Access');
      request.sdTakeAcceptedFrom(accepted);
      expect(request.authorized, isTrue);
      expect(request.sdProfile, 'Full Access');
      expect([request.keyboard, request.clipboard, request.file, request.audio, request.restart, request.recording, request.blockInput, request.privacyMode], everyElement(isTrue));
    });

    test('and goes down to fewer permissions just the same (a profile can allow less than the home screen)', () {
      final request = _client(all: true, profile: 'Default');
      final accepted = _client(all: false, profile: 'Screen Sharing');
      request.sdTakeAcceptedFrom(accepted);
      expect(request.sdProfile, 'Screen Sharing');
      expect([request.keyboard, request.clipboard, request.file, request.audio, request.restart, request.recording, request.blockInput, request.privacyMode], everyElement(isFalse));
    });

    test('keeps who it is: the name, the ID and the number of the connection', () {
      final request = _client(all: false);
      request.sdTakeAcceptedFrom(_client(all: true, profile: 'Full Access'));
      expect([request.id, request.name, request.peerId], [7, 'Info', 'InfoDesk']);
    });
  });

  group('how the connection reached the computer', () {
    test('is taken once, and told "not changed" when the same thing comes again', () {
      final c = _client(all: true);
      expect(c.sdRelay, isNull);
      expect(c.sdSetLink(relay: true, delay: 106), isTrue);
      expect([c.sdRelay, c.sdDelay], [true, 106]);
      expect(c.sdSetLink(relay: true, delay: 106), isFalse);
      expect(c.sdSetLink(relay: true, delay: 140), isTrue);
      expect(c.sdSetLink(relay: false, delay: 140), isTrue);
    });
  });
}
