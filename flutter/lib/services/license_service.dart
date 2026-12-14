import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'server_profile.dart';
import '../models/platform_model.dart';

/// How long a confirmed registration stays fresh, and how long to wait before trying again after a failed attempt.
const int kRegistrationFreshSeconds = 12 * 60 * 60;
const int kRegistrationRetrySeconds = 15 * 60;

/// How long the app waits for its own core (a call that never answers must not stop the registration).
const Duration _kCoreWait = Duration(seconds: 20);

/// Whether the registration with the licence server has to be sent again now: when it was never confirmed, was confirmed by another version
/// of the app (the first start after an update), or the last confirmation is older than [kRegistrationFreshSeconds]; but not right after a
/// failed attempt ([kRegistrationRetrySeconds]). Times are seconds since 1970; 0 = never.
bool registrationRefreshDue({
  required int nowSec,
  required int lastOkSec,
  required int lastTrySec,
  required String lastVersion,
  required String version,
}) {
  final stale = lastOkSec <= 0 || lastVersion != version || nowSec - lastOkSec >= kRegistrationFreshSeconds;
  if (!stale) return false;
  final failedLately = lastTrySec > lastOkSec && nowSec - lastTrySec < kRegistrationRetrySeconds;
  return !failedLately;
}

/// A refusal from the license server with its machine-readable code (DEVICE_LIMIT, DEVICE_ALREADY_BOUND, ...).
/// toString() is the plain message, so code that just prints the error keeps working.
class LicenseException implements Exception {
  final String message;
  final String? code;
  final Map<String, dynamic>? data;
  const LicenseException(this.message, {this.code, this.data});

  @override
  String toString() => message;
}

/// Time left until a usage limit closes the connection (the server's `countdown`); null when there is nothing to show.
class SessionCountdownData {
  final int seconds;
  final int warnMinutes;
  final String reason;
  const SessionCountdownData(this.seconds, this.warnMinutes, this.reason);

  static SessionCountdownData? fromJson(dynamic json) {
    if (json is! Map) return null;
    final seconds = json['seconds'];
    final warn = json['warn_minutes'];
    if (seconds is! num || warn is! num) return null;
    return SessionCountdownData(
        seconds.toInt(), warn.toInt(), json['reason'] as String? ?? 'session');
  }
}

/// A whole number out of a JSON value that may arrive as 117 or 117.3 (`as int?` throws on the second, and the throw made the
/// session start fail open without its relay ticket). null when it is not a number.
int? wholeNumberFrom(dynamic v) => v is num ? v.round() : null;

/// The relay only lets in connections that carry a ticket from the license server (in the answer's `relay` field).
String? relayTicketFrom(dynamic json) =>
    json is Map && json['ticket'] is String ? json['ticket'] as String : null;

/// Local option the Rust core reads right before it connects (see src/sd_ticket.rs): `sd_ticket:<host id>`.
String relayTicketOption(String peerId) {
  final id = peerId.split('@').first.split(',').first.replaceAll(' ', '');
  return 'sd_ticket:$id';
}

/// One line of the plan card in the limit dialog (the server's `notice.rows`): a limit of the plan, [hit] = the one that was reached.
class LimitRow {
  final String label;
  final String value;
  final bool hit;
  const LimitRow(this.label, this.value, {this.hit = false});
}

/// What the server says about a plan limit that refused or ended a session (`notice` in its answer): which limit it was, the
/// plan's numbers and where to upgrade. null from an older server: the app then shows its generic text.
class LimitNotice {
  final String kind; // concurrent | daily | session
  final String title;
  final String message;
  final String planName;
  final List<LimitRow> rows;

  /// null = nothing to upgrade to (the plan is already the largest)
  final String? upgradeLabel;
  final String? upgradeUrl;

  /// more connections as an add-on (only when one is for sale and the plan has a limit): a second button next to Upgrade
  final String? addonLabel;
  final String? addonUrl;
  const LimitNotice({
    required this.kind,
    required this.title,
    required this.message,
    this.planName = '',
    this.rows = const [],
    this.upgradeLabel,
    this.upgradeUrl,
    this.addonLabel,
    this.addonUrl,
  });

  static LimitNotice? fromJson(dynamic json) {
    if (json is! Map) return null;
    final title = json['title'];
    final message = json['message'];
    if (title is! String || message is! String) return null;
    final rows = <LimitRow>[];
    final rawRows = json['rows'];
    if (rawRows is List) {
      for (final r in rawRows) {
        if (r is Map && r['label'] is String && r['value'] is String) {
          rows.add(LimitRow(r['label'] as String, r['value'] as String,
              hit: r['hit'] == true));
        }
      }
    }
    final up = json['upgrade'];
    final canUpgrade = up is Map &&
        up['available'] == true &&
        up['label'] is String &&
        up['url'] is String;
    final addon = json['addon'];
    final canAddon = addon is Map &&
        addon['available'] == true &&
        addon['label'] is String &&
        addon['url'] is String;
    final plan = json['plan'];
    return LimitNotice(
      kind: json['kind'] is String ? json['kind'] as String : '',
      title: title,
      message: message,
      planName: plan is Map && plan['name'] is String ? plan['name'] as String : '',
      rows: rows,
      upgradeLabel: canUpgrade ? up['label'] as String : null,
      upgradeUrl: canUpgrade ? up['url'] as String : null,
      addonLabel: canAddon ? addon['label'] as String : null,
      addonUrl: canAddon ? addon['url'] as String : null,
    );
  }
}

/// Which sign-in a session start uses: the one in the shared config (the main window writes it when the person signs in or out), which
/// is empty when nobody is signed in. A window keeps its own copy of the token from when it was opened; that copy goes stale.
String? tokenForSessionStart(String? ownCopy, String shared) {
  final s = shared.trim();
  return s.isEmpty ? null : s;
}

/// The sentence shown when the server refuses a sign-in: the server's own text, a hint how many tries are left once it is close
/// (a blocked address cannot sign in at all), how long to wait after a 429, and a sentence a person can act on when the answer
/// is not ours (a proxy page, plain text).
/// The server's answer as a JSON object, or an empty one when it is not (a proxy page, plain text such as a rate-limit message):
/// a `FormatException` must never reach the screen.
Map<String, dynamic> jsonObjectOrEmpty(String body) {
  try {
    final v = jsonDecode(body);
    return v is Map<String, dynamic> ? v : <String, dynamic>{};
  } catch (_) {
    return <String, dynamic>{};
  }
}

String loginFailureMessage(int status, Map<String, dynamic> data) {
  final error = data['error'] is String ? data['error'] as String : '';
  final code = data['code'];
  if (code == 'RATE_LIMITED' ||
      code == 'RETRY_LATER' ||
      (status == 429 && error.isEmpty)) {
    final s = data['retry_after'] is num ? (data['retry_after'] as num).round() : 0;
    final wait = s > 90
        ? '${(s / 60).ceil()} minutes'
        : s > 0
            ? '$s second${s == 1 ? '' : 's'}'
            : 'a few minutes';
    return 'Too many requests from your network, so this sign-in was not checked. Please try again in $wait.';
  }
  final left = data['attempts_left'];
  if ((code == 'BAD_LOGIN' || code == 'BAD_CODE') && left is num && left <= 3) {
    final n = left.toInt();
    return '${error.replaceFirst(RegExp(r'\.?$'), '.')} $n attempt${n == 1 ? '' : 's'} left before this network address is blocked.';
  }
  if (error.isNotEmpty) return error;
  return status >= 500
      ? 'The server did not answer properly. Please try again in a moment.'
      : 'Login failed';
}

/// The code of a refused session start: the server's own, else the one its status stands for ("Device not registered" is a 404 without a code).
String sessionRefusalCode(int status, Map<String, dynamic> data) =>
    data['code'] as String? ?? (status == 404 ? 'DEVICE_NOT_FOUND' : 'DENIED');

/// A refusal that says this app's stored device id is no good (the device was removed, or the id belongs to another server): register again and ask once more.
bool sessionNeedsNewDeviceId(String code) =>
    code == 'DEVICE_INACTIVE' || code == 'DEVICE_NOT_FOUND';

class SessionCheckResult {
  final bool allowed;
  final String code;
  final String? sessionToken;
  final int? minutesRemainingToday;
  final int? sessionLimitMinutes;
  final SessionCountdownData? countdown;
  final String? relayTicket;
  final LimitNotice? notice;

  const SessionCheckResult({
    required this.allowed,
    this.code = '',
    this.sessionToken,
    this.minutesRemainingToday,
    this.sessionLimitMinutes,
    this.countdown,
    this.relayTicket,
    this.notice,
  });
}

class HeartbeatResult {
  final bool allowed;
  final String code;

  /// true when the server really answered (false = network error, the previous countdown keeps running)
  final bool answered;
  final SessionCountdownData? countdown;
  final String? relayTicket;
  final LimitNotice? notice;
  const HeartbeatResult(
      {required this.allowed,
      this.code = '',
      this.answered = false,
      this.countdown,
      this.relayTicket,
      this.notice});

  /// The server no longer knows this session (it was ended on the server side, e.g. by the host's late report of another
  /// connection). That says nothing about the plan: the app starts a new session and the connection carries on.
  bool get lost => !allowed && (code == 'SESSION_NOT_FOUND' || code == 'DEVICE_NOT_FOUND');
}

class LicenseService {
  LicenseService._();
  static final instance = LicenseService._();

  String? _deviceId;
  String? _fingerprint;
  String? _authToken;

  final isLoggedInRx = false.obs;

  Timer? _sessionTimer;

  /// Called after this login was revoked on the server (e.g. an admin removed this device from the
  /// account) and the local sign-in has been cleared, so the UI can reset its own user state.
  void Function()? onSessionRevoked;

  final _signedOut = StreamController<void>.broadcast();

  /// Fires when this app signs out (the user did it, or the server revoked the login). Everything that holds a connection under that
  /// sign-in must let go at once: the remote windows close and their media / input streams stop (see UserModel).
  Stream<void> get onSignedOut => _signedOut.stream;

  String? get authToken => _authToken;
  String? get deviceId => _deviceId;

  /// SHA-256 hardware fingerprint: the same value the console and the customer portal show as "FP".
  String? get hardwareFingerprint => _fingerprint;
  bool get isLoggedIn => _authToken != null;

  // Keys used in both SharedPreferences and bind config (cross-window).
  static const _kAuthTokenKey = 'sd_auth_token';
  static const _kDeviceIdKey = 'sd_device_id';
  // when (seconds since 1970) and by which app version the registration was last confirmed by the server, and when it was last tried
  static const _kRegAtKey = 'sd_reg_at';
  static const _kRegVerKey = 'sd_reg_ver';
  static const _kRegTryKey = 'sd_reg_try';

  Future<void> init() async {
    // SharedPreferences is only available in the main window on macOS
    // (secondary windows lack the platform channel). We always mirror
    // the token and device ID to bind.mainSetLocalOption so that
    // remote/file-transfer windows can read them via bind.mainGetLocalOption.
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (e) {
      debugPrint('LicenseService.init: SharedPreferences unavailable ($e)');
    }

    // --- Read auth token ---
    if (prefs != null) {
      _authToken = prefs.getString(_kAuthTokenKey);
      isLoggedInRx.value = _authToken != null;
      // Mirror into the cross-window config so secondary windows can read it.
      if (_authToken != null) {
        bind.mainSetLocalOption(key: _kAuthTokenKey, value: _authToken!);
      }
      _startSessionWatch(); // main window only: notice when the server revokes this login
    } else {
      // Secondary window: read from the Rust config file (shared across all windows).
      final stored = bind.mainGetLocalOption(key: _kAuthTokenKey);
      if (stored.isNotEmpty) {
        _authToken = stored;
        isLoggedInRx.value = true;
      }
      // If device ID is already cached in config, skip the registration call.
      final storedDeviceId = bind.mainGetLocalOption(key: _kDeviceIdKey);
      if (storedDeviceId.isNotEmpty) {
        _deviceId = storedDeviceId;
        return;
      }
    }

    // --- Device registration ---
    try {
      await _registerNow(prefs);
    } catch (e) {
      debugPrint('LicenseService.init device registration error: $e');
      _logRegistration('start: could not register ($e)');
      // Fall back to whatever we have cached.
      if (_deviceId == null) {
        _deviceId = prefs?.getString(_kDeviceIdKey);
      }
      if (_deviceId == null) {
        final cached = bind.mainGetLocalOption(key: _kDeviceIdKey);
        if (cached.isNotEmpty) _deviceId = cached;
      }
    }
  }

  /// Sends the registration of this device (hardware fingerprint, details, signature) and keeps the answer: the device id, and when and by
  /// which version of the app it was confirmed ([startRegistrationRefresh] reads that). Returns the HTTP status; throws when the request
  /// could not be made.
  Future<int> _registerNow(SharedPreferences? prefs) async {
    final fingerprint = await _getHardwareFingerprint();
    _fingerprint = fingerprint;
    final platform = _getPlatform();

    final headers = <String, String>{'Content-Type': 'application/json'};
    if (_authToken != null) headers['Authorization'] = 'Bearer $_authToken';

    final fields = <String, dynamic>{
      'hardware_fingerprint': fingerprint,
      'platform': platform,
      ...await _identityFields(),
    };
    final details = await _registrationDetails();
    if (details != null) fields['system_info'] = details;
    Future<http.Response> register(int clockOffset) async => http
        .post(
          Uri.parse('$kLicenseApiUrl/api/devices/register'),
          headers: {...headers, ...await _registrationSignature(fields, clockOffset)},
          body: jsonEncode(fields),
        )
        .timeout(const Duration(seconds: 10));
    var response = await register(0);
    // a clock that is more than a minute off: the answer tells the server's time, so try once more with it
    if (response.statusCode == 401) {
      try {
        final answer = jsonDecode(response.body) as Map<String, dynamic>;
        final serverTime = answer['server_time'];
        if (answer['code'] == 'CLOCK_SKEW' && serverTime is int) {
          response = await register(serverTime - DateTime.now().millisecondsSinceEpoch ~/ 1000);
        }
      } catch (_) {}
    }

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      _deviceId = data['device_id'] as String?;
      if (_deviceId != null) {
        await prefs?.setString(_kDeviceIdKey, _deviceId!);
        bind.mainSetLocalOption(key: _kDeviceIdKey, value: _deviceId!);
      }
      bind.mainSetLocalOption(key: _kRegAtKey, value: '${DateTime.now().millisecondsSinceEpoch ~/ 1000}');
      bind.mainSetLocalOption(key: _kRegVerKey, value: await _appVersion());
    } else if (response.statusCode == 403 && _authToken != null) {
      // this device may not use the account (no free slot / linked to someone else): the server has already
      // revoked this login, so drop it here too instead of waiting for the next check
      final code = (jsonDecode(response.body) as Map<String, dynamic>)['code'];
      if (code == 'DEVICE_LIMIT' || code == 'DEVICE_ALREADY_BOUND') await _signOutLocally();
    }
    _logRegistration('server answered ${response.statusCode}');
    return response.statusCode;
  }

  Timer? _registrationTimer;
  bool _registrationRefreshing = false;

  /// Main window only. The registration the server keeps for this device, and the "Registration check" the console shows from it, was only
  /// sent by an app that found no saved device id; an installed app that already had one never sent it again, so the record kept the result of
  /// its first (or an old, unsigned) registration for good. Here the app confirms its registration on its own: 20 seconds after it opens, then
  /// every 30 minutes while it is open, whenever the last confirmation is older than 12 hours or was made by another version of the app
  /// (the first start after an update). A failed attempt is retried after 15 minutes. It does not look at the saved device id, so nothing
  /// the app saved earlier can stop it, and every wait on the app's core is bounded, so it cannot hang. Each step is written to the app's log.
  void startRegistrationRefresh() {
    _registrationTimer?.cancel();
    Timer(const Duration(seconds: 20), _refreshRegistration);
    _registrationTimer = Timer.periodic(const Duration(minutes: 30), (_) => _refreshRegistration());
  }

  Future<void> _refreshRegistration() async {
    if (_registrationRefreshing) return;
    _registrationRefreshing = true;
    try {
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final version = await _appVersion();
      int saved(String key) => int.tryParse(bind.mainGetLocalOption(key: key)) ?? 0;
      if (!registrationRefreshDue(
        nowSec: now,
        lastOkSec: saved(_kRegAtKey),
        lastTrySec: saved(_kRegTryKey),
        lastVersion: bind.mainGetLocalOption(key: _kRegVerKey),
        version: version,
      )) {
        return;
      }
      bind.mainSetLocalOption(key: _kRegTryKey, value: '$now');
      _logRegistration('refresh: sending (version $version)');
      SharedPreferences? prefs;
      try {
        prefs = await SharedPreferences.getInstance();
      } catch (_) {}
      await _registerNow(prefs);
    } catch (e) {
      _logRegistration('refresh failed: $e');
    } finally {
      _registrationRefreshing = false;
    }
  }

  Future<String> _appVersion() async {
    try {
      return (await bind.mainGetVersion().timeout(_kCoreWait)).trim();
    } catch (_) {
      return '';
    }
  }

  /// One line in the app's log file (never anything secret): why a registration did or did not happen.
  void _logRegistration(String message) {
    try {
      final line = message.replaceAll(RegExp(r'[\r\n]+'), ' ');
      unawaited(bind
          .mainGetCommon(key: 'sd-reg-log:${line.length > 160 ? line.substring(0, 160) : line}')
          .timeout(const Duration(seconds: 5))
          .then((_) {}, onError: (_) {}));
    } catch (_) {}
  }

  /// [peerId] = RustDesk id of the host this app is about to control. The backend uses it to merge the host's own
  /// report of the connection into this one session (otherwise one connection is counted twice).
  /// The sign-in lives in the main window. A remote-session window loaded its own copy of the token when it was opened and kept it: after
  /// the person signed in (or out) in the main window the session started as a guest (or with a revoked token) and was refused for a limit
  /// the account does not have, until the app was restarted. The shared config is always current, so every session start reads it first.
  void _syncAuthToken() {
    final next = tokenForSessionStart(_authToken, bind.mainGetLocalOption(key: _kAuthTokenKey));
    if (next != _authToken) {
      _authToken = next;
      isLoggedInRx.value = next != null;
    }
  }

  /// [deferred]: the minutes count from the moment the other side has accepted the connection (see [heartbeat] `connected`), not from now.
  Future<SessionCheckResult> checkAndStartSession({String? peerId, bool deferred = false}) async {
    _syncAuthToken();
    if (_deviceId == null) {
      // Device not registered yet (e.g. after delink+logout). Re-register now so
      // the backend can apply free-tier limits rather than letting the session
      // through unchecked. Only fail open if registration itself errors out.
      await init();
      if (_deviceId == null) return const SessionCheckResult(allowed: true);
    }
    final result = await _doSessionStart(_deviceId!, peerId, deferred);
    if (sessionNeedsNewDeviceId(result.code)) {
      // Stale device_id — clear it, re-register, and retry once.
      _deviceId = null;
      bind.mainSetLocalOption(key: _kDeviceIdKey, value: '');
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_kDeviceIdKey);
      } catch (_) {}
      await init();
      if (_deviceId == null) return const SessionCheckResult(allowed: true);
      final retry = await _doSessionStart(_deviceId!, peerId, deferred);
      // If backend still reports DEVICE_INACTIVE for an authenticated user,
      // fail open so valid subscribers aren't blocked by a backend data issue.
      if (retry.code == 'DEVICE_INACTIVE' && _authToken != null) {
        debugPrint('LicenseService: DEVICE_INACTIVE persists after re-register; failing open for authenticated user');
        return const SessionCheckResult(allowed: true);
      }
      return retry;
    }
    return result;
  }

  Future<SessionCheckResult> _doSessionStart(String deviceId, String? peerId, [bool deferred = false]) async {
    try {
      final headers = <String, String>{'Content-Type': 'application/json'};
      if (_authToken != null) headers['Authorization'] = 'Bearer $_authToken';
      final body = <String, dynamic>{'device_id': deviceId};
      if (deferred) body['deferred'] = true;
      // the host's id as typed ("123 456 789@server" -> 123456789) and our own id
      final host = (peerId ?? '').split('@').first.split(',').first.replaceAll(' ', '');
      if (host.isNotEmpty) body['peer_id'] = host;
      try {
        final mine = await bind.mainGetMyId();
        if (mine.isNotEmpty) body['client_rd_id'] = mine;
      } catch (_) {}
      try {
        final version = (await bind.mainGetVersion()).trim();
        if (version.isNotEmpty) body['app_version'] = version;
      } catch (_) {}
      // this computer's Windows edition and company-domain membership (business use is detected from them)
      try {
        final details = await _registrationDetails();
        if (details != null) {
          body['system_info'] = {
            if (details['os'] != null) 'os': details['os'],
            'domain_joined': details['domain_joined'] == true,
          };
        }
      } catch (_) {}
      final response = await http
          .post(
            Uri.parse('$kLicenseApiUrl/api/sessions/start'),
            headers: headers,
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 8));

      final data = jsonDecode(response.body) as Map<String, dynamic>;

      if (response.statusCode == 200) {
        final limits = data['limits'] as Map<String, dynamic>?;
        return SessionCheckResult(
          allowed: true,
          sessionToken: data['session_token'] as String?,
          minutesRemainingToday: wholeNumberFrom(limits?['minutes_remaining_today']),
          sessionLimitMinutes: wholeNumberFrom(limits?['session_limit_minutes']),
          countdown: SessionCountdownData.fromJson(data['countdown']),
          relayTicket: relayTicketFrom(data['relay']),
        );
      }
      return SessionCheckResult(
        allowed: false,
        code: sessionRefusalCode(response.statusCode, data),
        notice: LimitNotice.fromJson(data['notice']),
      );
    } catch (e) {
      debugPrint('LicenseService._doSessionStart error: $e');
      return const SessionCheckResult(allowed: true); // fail open
    }
  }

  /// The session token belongs to the connection that started the session (several connections can be open at once, so it
  /// is not kept here).
  /// [connected]: the other side has accepted the connection; the session's minutes start counting now. The answer is a heartbeat's.
  Future<HeartbeatResult> heartbeat(String? sessionToken, {bool connected = false}) async {
    if (sessionToken == null) return const HeartbeatResult(allowed: true);
    try {
      final response = await http
          .post(
            Uri.parse('$kLicenseApiUrl/api/sessions/${connected ? 'connected' : 'heartbeat'}'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'session_token': sessionToken}),
          )
          .timeout(const Duration(seconds: 8));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      return HeartbeatResult(
        allowed: data['allowed'] as bool? ?? true,
        code: data['code'] as String? ?? '',
        answered: true,
        countdown: SessionCountdownData.fromJson(data['countdown']),
        relayTicket: relayTicketFrom(data['relay']),
        notice: LimitNotice.fromJson(data['notice']),
      );
    } catch (e) {
      debugPrint('LicenseService.heartbeat error: $e');
      return const HeartbeatResult(allowed: true); // fail open
    }
  }

  Future<void> endSession(String? token) async {
    if (token == null) return;
    try {
      await http
          .post(
            Uri.parse('$kLicenseApiUrl/api/sessions/end'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'session_token': token}),
          )
          .timeout(const Duration(seconds: 5));
    } catch (e) {
      debugPrint('LicenseService.endSession error: $e');
    }
  }

  Future<Map<String, dynamic>> login(String username, String password) async {
    // The server only signs an account in on its linked devices, or on a new one while a slot is free: it needs to know
    // which device this is.
    String? fingerprint = _fingerprint;
    try {
      fingerprint ??= await _getHardwareFingerprint();
      _fingerprint = fingerprint;
    } catch (_) {}
    final response = await http
        .post(
          Uri.parse('$kLicenseApiUrl/api/auth/login'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'username': username,
            'password': password,
            if (fingerprint != null) 'hardware_fingerprint': fingerprint,
          }),
        )
        .timeout(const Duration(seconds: 10));

    Map<String, dynamic> data;
    try {
      data = jsonDecode(response.body) as Map<String, dynamic>;
    } catch (_) {
      data = <String, dynamic>{}; // not ours (a proxy page, plain text): the status code still says what happened
    }
    if (response.statusCode == 200 && data['token'] is String) {
      _authToken = data['token'] as String?;
      isLoggedInRx.value = true;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kAuthTokenKey, _authToken!);
      // Mirror to cross-window config immediately so secondary windows pick it up.
      bind.mainSetLocalOption(key: _kAuthTokenKey, value: _authToken!);
      await init(); // re-register device bound to account
      return data;
    }
    throw LicenseException(loginFailureMessage(response.statusCode, data),
        code: data['code'] as String? ??
            (response.statusCode == 429 ? 'RATE_LIMITED' : null),
        data: data);
  }

  Future<Map<String, dynamic>> register(String username, String email, String password) async {
    final response = await http
        .post(
          Uri.parse('$kLicenseApiUrl/api/auth/register'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'username': username, 'email': email, 'password': password}),
        )
        .timeout(const Duration(seconds: 10));

    final data = jsonObjectOrEmpty(response.body);
    if (response.statusCode == 201 && data['token'] is String) {
      _authToken = data['token'] as String?;
      isLoggedInRx.value = true;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kAuthTokenKey, _authToken!);
      bind.mainSetLocalOption(key: _kAuthTokenKey, value: _authToken!);
      await init();
      return data;
    }
    throw Exception(data['error'] ?? loginFailureMessage(response.statusCode, data));
  }

  void _startSessionWatch() {
    _sessionTimer?.cancel();
    _sessionTimer = null;
    if (_authToken == null) return;
    _sessionTimer = Timer.periodic(const Duration(seconds: 60), (_) => _checkSession());
    _checkSession();
  }

  /// A revoked login (admin unbound this device, session removed) answers 401 on any authenticated
  /// call. Anything else (offline, server error, older backend) is ignored: never sign out on doubt.
  Future<void> _checkSession() async {
    final token = _authToken;
    if (token == null) return;
    try {
      final response = await http.get(
        Uri.parse('$kLicenseApiUrl/api/auth/me'),
        headers: {'Authorization': 'Bearer $token'},
      ).timeout(const Duration(seconds: 8));
      if (response.statusCode == 401 && token == _authToken) {
        await _signOutLocally();
      }
    } catch (_) {}
  }

  Future<void> _signOutLocally() async {
    _sessionTimer?.cancel();
    _sessionTimer = null;
    _authToken = null;
    isLoggedInRx.value = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kAuthTokenKey);
    } catch (_) {}
    bind.mainSetLocalOption(key: _kAuthTokenKey, value: '');
    _signedOut.add(null);
    onSessionRevoked?.call();
  }

  Future<void> logout() async {
    final token = _authToken;
    _sessionTimer?.cancel();
    _sessionTimer = null;
    _authToken = null;
    isLoggedInRx.value = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kAuthTokenKey);
    // Clear from cross-window config too.
    bind.mainSetLocalOption(key: _kAuthTokenKey, value: '');
    // the token is gone: tell everything that holds a connection under it, before the (slower) call to the server
    _signedOut.add(null);
    // Revoke the login_session on the backend so it no longer counts toward
    // the concurrent session limit. Fire-and-forget: local logout must succeed
    // even if the network call fails.
    if (token != null) {
      try {
        await http
            .post(
              Uri.parse('$kLicenseApiUrl/api/auth/logout'),
              headers: {'Authorization': 'Bearer $token'},
            )
            .timeout(const Duration(seconds: 8));
      } catch (_) {}
    }
  }

  /// The body of an authenticated GET. Anything but a 200 is an error: an error message must never be read as account data
  /// (the account screen would show "Free" for a paid account whose request failed).
  Future<Map<String, dynamic>> _getAccountData(String path) async {
    if (_authToken == null) throw Exception('Not logged in');
    final response = await http.get(
      Uri.parse('$kLicenseApiUrl$path'),
      headers: {'Authorization': 'Bearer $_authToken'},
    ).timeout(const Duration(seconds: 10));
    Map<String, dynamic>? data;
    try {
      data = jsonDecode(response.body) as Map<String, dynamic>?;
    } catch (_) {}
    if (response.statusCode != 200 || data == null) {
      throw LicenseException(loginFailureMessage(response.statusCode, data ?? <String, dynamic>{}),
          code: data?['code'] as String? ??
              (response.statusCode == 429 ? 'RATE_LIMITED' : null),
          data: data);
    }
    return data;
  }

  Future<Map<String, dynamic>> getSubscription() => _getAccountData('/api/subscription');

  /// The limits of the free tier (what applies once a paid plan has run out), or null if they cannot be read.
  Future<Map<String, dynamic>?> getFreeTier() async {
    if (_authToken == null) return null;
    try {
      final response = await http.get(
        Uri.parse('$kLicenseApiUrl/api/subscription/tiers'),
        headers: {'Authorization': 'Bearer $_authToken'},
      ).timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return null;
      final tiers = jsonDecode(response.body);
      if (tiers is! List) return null;
      for (final t in tiers) {
        if (t is Map<String, dynamic> && t['tier_name'] == 'free') return t;
      }
    } catch (_) {}
    return null;
  }

  /// Who is signed in ({ user: { username, email, ... } }).
  Future<Map<String, dynamic>> getProfile() => _getAccountData('/api/auth/me');

  /// How much the account's computers were used, day by day (`GET /api/devices/usage`); null when nobody is signed in or the server does not answer.
  Future<Map<String, dynamic>?> getDeviceUsage() async {
    try {
      return await _getAccountData('/api/devices/usage');
    } catch (_) {
      return null;
    }
  }

  /// One device may be unbound per 30 days: { days, locked, last_at, next_allowed_at }, or null if it cannot be read
  /// (the server still enforces the limit when the delink is sent).
  Future<Map<String, dynamic>?> getUnbindStatus() async {
    if (_authToken == null) return null;
    try {
      final response = await http.get(
        Uri.parse('$kLicenseApiUrl/api/devices'),
        headers: {'Authorization': 'Bearer $_authToken'},
      ).timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return null;
      final unbind = (jsonDecode(response.body) as Map<String, dynamic>)['unbind'];
      return unbind is Map<String, dynamic> ? unbind : null;
    } catch (_) {
      return null;
    }
  }

  /// The signed-in account's devices as the server lists them (`GET /api/devices`, with their MAC addresses for Wake on LAN);
  /// null when nobody is signed in or the server does not answer.
  Future<dynamic> accountDevicesAnswer() async {
    if (_authToken == null) return null;
    try {
      final response = await http.get(
        Uri.parse('$kLicenseApiUrl/api/devices'),
        headers: {'Authorization': 'Bearer $_authToken'},
      ).timeout(const Duration(seconds: 8));
      return response.statusCode == 200 ? jsonDecode(response.body) : null;
    } catch (_) {
      return null;
    }
  }

  /// The numeric ID of the computer that has this alias (`GET /api/devices/resolve`); null when nobody is signed in, no computer has that alias, or the
  /// server does not answer in time (the caller then goes on with what was typed).
  Future<String?> resolveAlias(String alias) async {
    if (_authToken == null) return null;
    try {
      final response = await http.get(
        Uri.parse('$kLicenseApiUrl/api/devices/resolve?alias=${Uri.encodeQueryComponent(alias)}'),
        headers: {'Authorization': 'Bearer $_authToken'},
      ).timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) return null;
      final id = jsonObjectOrEmpty(response.body)['rustdesk_id'];
      return id is String && id.isNotEmpty ? id : null;
    } catch (_) {
      return null;
    }
  }

  /// The alias this computer has on the server; null when it has none, nobody is signed in, or the server does not answer.
  Future<String?> thisDeviceAlias() async {
    final id = _deviceId;
    final answer = await accountDevicesAnswer();
    if (id == null || answer is! Map) return null;
    final list = answer['devices'];
    if (list is! List) return null;
    for (final d in list) {
      if (d is Map && d['id'] == id) {
        final alias = d['alias'];
        return alias is String && alias.isNotEmpty ? alias : null;
      }
    }
    return null;
  }

  /// Gives this computer an alias, or removes it (null or empty). Null when it worked, else the message to show.
  Future<String?> setThisDeviceAlias(String? alias) async {
    final id = _deviceId;
    if (_authToken == null || id == null) return 'Sign in on this computer first.';
    try {
      final response = await http
          .put(
            Uri.parse('$kLicenseApiUrl/api/devices/$id/alias'),
            headers: {'Authorization': 'Bearer $_authToken', 'Content-Type': 'application/json'},
            body: jsonEncode({'alias': alias}),
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) return null;
      final error = jsonObjectOrEmpty(response.body)['error'];
      return error is String && error.isNotEmpty ? error : 'Could not save the alias (${response.statusCode}).';
    } catch (_) {
      return 'The server did not answer. Try again.';
    }
  }

  Future<void> delinkCurrentDevice() async {
    final id = _deviceId;
    if (id == null) throw Exception('No device linked');
    final headers = <String, String>{'Content-Type': 'application/json'};
    if (_authToken != null) headers['Authorization'] = 'Bearer $_authToken';
    final response = await http
        .delete(
          Uri.parse('$kLicenseApiUrl/api/devices/$id'),
          headers: headers,
        )
        .timeout(const Duration(seconds: 10));
    if (response.statusCode != 200 && response.statusCode != 204) {
      final data = jsonObjectOrEmpty(response.body);
      throw Exception(data['error'] ?? (response.statusCode == 429 ? loginFailureMessage(429, data) : 'Delink failed (${response.statusCode})'));
    }
    _deviceId = null;
    bind.mainSetLocalOption(key: _kDeviceIdKey, value: '');
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kDeviceIdKey);
    } catch (_) {}
  }

  Future<String> _getHardwareFingerprint() async {
    final plugin = DeviceInfoPlugin();
    String rawId;
    try {
      if (Platform.isWindows) {
        final info = await plugin.windowsInfo;
        rawId = info.deviceId;
      } else if (Platform.isMacOS) {
        final info = await plugin.macOsInfo;
        rawId = info.systemGUID ?? info.computerName;
      } else if (Platform.isLinux) {
        final info = await plugin.linuxInfo;
        rawId = info.machineId ?? info.id;
      } else if (Platform.isAndroid) {
        final info = await plugin.androidInfo;
        rawId = info.id;
      } else if (Platform.isIOS) {
        final info = await plugin.iosInfo;
        rawId = info.identifierForVendor ?? info.name;
      } else {
        rawId = 'web';
      }
    } catch (e) {
      rawId = 'fallback-${Platform.operatingSystem}';
    }
    final bytes = utf8.encode('systemdesk:$rawId');
    return sha256.convert(bytes).toString();
  }

  /// Computer name + the RustDesk id/uuid this install connects with, so the backend links the
  /// device exactly instead of guessing by IP. Empty values are left out.
  /// The machine's details for the registration (version, system, processor, memory, user), read by the Rust core; null when it cannot say.
  Future<Map<String, dynamic>?> _registrationDetails() async {
    try {
      final info = jsonDecode(await bind.mainGetCommon(key: 'sd-reg-info').timeout(_kCoreWait));
      return info is Map<String, dynamic> && info.isNotEmpty ? info : null;
    } on TimeoutException {
      rethrow; // the core did not answer: the registration is tried again later, not sent without its details
    } catch (_) {
      return null;
    }
  }

  /// The signature headers of the registration request (see src/sd_reg.rs); none when this build has no key.
  Future<Map<String, String>> _registrationSignature(Map<String, dynamic> fields, int clockOffset) async {
    try {
      final ts = DateTime.now().millisecondsSinceEpoch ~/ 1000 + clockOffset;
      final random = Random.secure();
      final nonce = List.generate(8, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
      final signature = await bind
          .mainGetCommon(
              key: 'sd-reg-sign:$ts|$nonce|${fields['hardware_fingerprint']}|${fields['platform']}|${fields['rustdesk_id'] ?? ''}|${fields['rustdesk_uuid'] ?? ''}')
          .timeout(_kCoreWait);
      if (signature.isEmpty) return {};
      return {'X-SD-Timestamp': '$ts', 'X-SD-Nonce': nonce, 'X-SD-Signature': signature};
    } on TimeoutException {
      rethrow; // never send it unsigned just because the core was slow: the registration is tried again later
    } catch (_) {
      return {};
    }
  }

  Future<Map<String, String>> _identityFields() async {
    final out = <String, String>{};
    try {
      final name = Platform.localHostname;
      if (name.isNotEmpty) out['device_name'] = name;
    } catch (_) {}
    try {
      final id = await bind.mainGetMyId().timeout(_kCoreWait);
      if (id.isNotEmpty) out['rustdesk_id'] = id;
      final uuid = await bind.mainGetUuid().timeout(_kCoreWait);
      if (uuid.isNotEmpty) out['rustdesk_uuid'] = uuid;
    } catch (e) {
      debugPrint('LicenseService: could not read RustDesk id/uuid ($e)');
    }
    return out;
  }

  String _getPlatform() {
    if (Platform.isWindows) return 'windows';
    if (Platform.isMacOS) return 'macos';
    if (Platform.isLinux) return 'linux';
    if (Platform.isAndroid) return 'android';
    if (Platform.isIOS) return 'ios';
    return 'web';
  }
}
