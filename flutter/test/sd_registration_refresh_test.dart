import 'package:flutter_hbb/services/license_service.dart';
import 'package:flutter_test/flutter_test.dart';

// The app confirms its registration with the licence server on its own (LicenseService.startRegistrationRefresh): never confirmed, confirmed
// by another version of the app, or confirmed more than 12 hours ago means it is due; a failed try holds it back for 15 minutes.
const now = 1800000000;
const hour = 3600;

bool due({int lastOk = now - hour, int lastTry = 0, String lastVersion = '1.5.30', String version = '1.5.30'}) =>
    registrationRefreshDue(nowSec: now, lastOkSec: lastOk, lastTrySec: lastTry, lastVersion: lastVersion, version: version);

void main() {
  test('an app that never confirmed its registration sends it', () {
    expect(due(lastOk: 0, lastVersion: ''), isTrue);
  });

  test('a registration confirmed an hour ago by this version is left alone', () {
    expect(due(), isFalse);
  });

  test('it is sent again after 12 hours, not before', () {
    expect(due(lastOk: now - 12 * hour + 1), isFalse);
    expect(due(lastOk: now - 12 * hour), isTrue);
    expect(due(lastOk: now - 30 * hour), isTrue);
  });

  test('the first start after an update sends it at once, however fresh the old confirmation is', () {
    expect(due(lastOk: now - 60, lastVersion: '1.5.29', version: '1.5.30'), isTrue);
  });

  test('a failed try holds it back for 15 minutes, then it is tried again', () {
    expect(due(lastOk: 0, lastVersion: '', lastTry: now - 5 * 60), isFalse);
    expect(due(lastOk: 0, lastVersion: '', lastTry: now - 15 * 60), isTrue);
    expect(due(lastOk: now - 20 * hour, lastTry: now - 60), isFalse);
  });

  test('a try that came before the last confirmation does not hold anything back', () {
    expect(due(lastOk: now - 13 * hour, lastTry: now - 14 * hour), isTrue);
  });

  test('a version that cannot be read does not make it due every time', () {
    expect(due(lastVersion: '', version: ''), isFalse);
  });
}
