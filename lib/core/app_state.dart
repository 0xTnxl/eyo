import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'api_client.dart';
import 'ledger.dart';
import 'nfc/card_data.dart';
import 'nfc/card_reader.dart';
import 'nfc/phone_nfc_reader.dart';
import 'nfc/usb_acr122u_reader.dart';

const kDemoStartMinor = 5000000; // NGN 50,000.00 of test money

class Activity {
  Activity(this.kind, this.title, this.amountMinor, this.at, {this.ok = true});
  final String kind; // send, receive, fund, offline, card
  final String title;
  final int amountMinor;
  final DateTime at;
  final bool ok;

  Map<String, dynamic> toJson() => {
    'kind': kind,
    'title': title,
    'amountMinor': amountMinor,
    'at': at.toIso8601String(),
    'ok': ok,
  };
  factory Activity.fromJson(Map<String, dynamic> j) => Activity(
    j['kind'] as String,
    j['title'] as String,
    j['amountMinor'] as int,
    DateTime.parse(j['at'] as String),
    ok: j['ok'] as bool? ?? true,
  );
}

class IssuedCard {
  IssuedCard(
    this.uid,
    this.label,
    this.issuedAt, {
    this.assignedRemote = false,
  });
  final String uid;
  final String label;
  final DateTime issuedAt;
  bool assignedRemote;

  Map<String, dynamic> toJson() => {
    'uid': uid,
    'label': label,
    'issuedAt': issuedAt.toIso8601String(),
    'assignedRemote': assignedRemote,
  };
  factory IssuedCard.fromJson(Map<String, dynamic> j) => IssuedCard(
    j['uid'] as String,
    j['label'] as String,
    DateTime.parse(j['issuedAt'] as String),
    assignedRemote: j['assignedRemote'] as bool? ?? false,
  );
}

/// Ids the server reported as rejected/failed in a reconcile response.
/// Reads `rejected`/`failed` lists (of ids or maps with an id) and
/// `results` entries whose status is not ok. Unknown shapes yield none.
Set<String> rejectedIds(Map<String, dynamic> data) {
  final out = <String>{};
  String? idOf(dynamic e) {
    if (e is Map) return (e['id'] ?? e['transactionId'])?.toString();
    return e?.toString();
  }

  for (final key in ['rejected', 'failed']) {
    final v = data[key];
    if (v is List) {
      for (final e in v) {
        final id = idOf(e);
        if (id != null) out.add(id);
      }
    }
  }
  final results = data['results'];
  if (results is List) {
    for (final e in results) {
      if (e is! Map) continue;
      final st = (e['status'] ?? '').toString().toLowerCase();
      final bad = e['success'] == false ||
          ['rejected', 'failed', 'error', 'invalid'].contains(st);
      final id = idOf(e);
      if (bad && id != null) out.add(id);
    }
  }
  return out;
}

class AppState extends ChangeNotifier {
  AppState({ApiClient? api, FlutterSecureStorage? secure})
    : api = api ?? ApiClient(),
      _secure = secure ?? const FlutterSecureStorage();

  final ApiClient api;
  final FlutterSecureStorage _secure;
  late SharedPreferences _prefs;

  bool ready = false;
  bool demoMode = true;
  ReaderKind readerKind = ReaderKind.phone;
  String? token;
  String? pinHash;
  Map<String, dynamic> user = {};
  int walletMinor = kDemoStartMinor;
  int remoteOfflineMinor = 0;
  String currency = 'NGN';
  bool hasWallet = false;
  OfflineLedger ledger = OfflineLedger();
  List<Activity> activity = [];
  List<IssuedCard> cards = [];
  String deviceId = '';
  bool deviceRegistered = false;
  bool syncing = false;
  String? lastSyncMessage;
  final _uuid = const Uuid();

  late final UsbAcr122uReader usbReader = UsbAcr122uReader();
  late final PhoneNfcReader phoneReader = PhoneNfcReader();
  CardReader get reader =>
      readerKind == ReaderKind.usb ? usbReader : phoneReader;

  bool get loggedIn => demoMode ? user.isNotEmpty : token != null;
  int get offlineMinor => demoMode ? ledger.totalBalance : remoteOfflineMinor;
  String get displayName {
    final n = (user['firstName'] ?? user['name'] ?? user['fullName'] ?? '')
        .toString();
    return n.isNotEmpty ? n : (user['phoneNumber'] ?? 'Eyo user').toString();
  }

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    demoMode = _prefs.getBool('demo') ?? true;
    readerKind = (_prefs.getString('reader') == 'usb')
        ? ReaderKind.usb
        : ReaderKind.phone;
    walletMinor = _prefs.getInt('walletMinor') ?? kDemoStartMinor;
    user = _decodeMap(_prefs.getString('user'));
    ledger = OfflineLedger.fromJson(_decodeMap(_prefs.getString('ledger')));
    activity = _decodeList(_prefs.getString('activity'))
        .map((e) => Activity.fromJson(e))
        .toList();
    cards = _decodeList(_prefs.getString('cards'))
        .map((e) => IssuedCard.fromJson(e))
        .toList();
    deviceId = _prefs.getString('deviceId') ?? _uuid.v4();
    await _prefs.setString('deviceId', deviceId);
    deviceRegistered = _prefs.getBool('deviceRegistered') ?? false;
    try {
      token = await _secure.read(key: 'token');
      pinHash = await _secure.read(key: 'pin');
    } catch (_) {
      token = null;
    }
    api.token = token;
    ready = true;
    notifyListeners();
  }

  Map<String, dynamic> _decodeMap(String? s) {
    if (s == null) return {};
    try {
      return Map<String, dynamic>.from(jsonDecode(s) as Map);
    } catch (_) {
      return {};
    }
  }

  List<Map<String, dynamic>> _decodeList(String? s) {
    if (s == null) return [];
    try {
      return (jsonDecode(s) as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _persist() async {
    await _prefs.setBool('demo', demoMode);
    await _prefs.setString('reader', readerKind.name);
    await _prefs.setInt('walletMinor', walletMinor);
    await _prefs.setString('user', jsonEncode(user));
    await _prefs.setString('ledger', jsonEncode(ledger.toJson()));
    await _prefs.setString(
      'activity',
      jsonEncode(activity.map((a) => a.toJson()).toList()),
    );
    await _prefs.setString(
      'cards',
      jsonEncode(cards.map((c) => c.toJson()).toList()),
    );
    await _prefs.setBool('deviceRegistered', deviceRegistered);
  }

  Future<void> _changed() async {
    notifyListeners();
    await _persist();
  }

  // Settings
  Future<void> setDemoMode(bool v) async {
    demoMode = v;
    await _changed();
  }

  Future<void> setReader(ReaderKind k) async {
    readerKind = k;
    await _changed();
  }

  // PIN (local, set at first launch)
  static String hashPin(String pin) {
    var h = 0xcbf29ce484222325;
    for (final b in utf8.encode('eyo:$pin')) {
      h ^= b;
      h = (h * 0x100000001b3) & 0x7FFFFFFFFFFFFFFF;
    }
    return h.toRadixString(16);
  }

  bool get hasPin => pinHash != null;
  bool verifyPin(String pin) => pinHash == hashPin(pin);

  Future<void> setPin(String pin) async {
    pinHash = hashPin(pin);
    try {
      await _secure.write(key: 'pin', value: pinHash);
    } catch (_) {}
    notifyListeners();
  }

  // Auth
  String? _extractToken(dynamic data) {
    if (data is Map) {
      for (final k in ['token', 'accessToken', 'jwt', 'access_token']) {
        if (data[k] is String) return data[k] as String;
      }
      if (data['data'] is Map) return _extractToken(data['data']);
    }
    return null;
  }

  Future<void> _storeSession(
    ApiResponse r,
    Map<String, dynamic> fallback,
  ) async {
    token = _extractToken(r.data);
    api.token = token;
    final u = r.map['user'] ?? r.map['profile'];
    user = u is Map ? Map<String, dynamic>.from(u) : {...fallback, ...r.map}
      ..remove('token')
      ..remove('accessToken');
    try {
      if (token != null) await _secure.write(key: 'token', value: token);
    } catch (_) {}
  }

  Future<void> register({
    required String firstName,
    required String lastName,
    required String phone,
    required String email,
    required String password,
  }) async {
    final fallback = {
      'firstName': firstName,
      'lastName': lastName,
      'phoneNumber': phone,
      'email': email,
    };
    if (demoMode) {
      user = {...fallback, 'id': _uuid.v4()};
      hasWallet = true;
      await _changed();
      return;
    }
    final r = await api.register({
      ...fallback,
      'fullName': '$firstName $lastName',
      'password': password,
    });
    if (_extractToken(r.data) == null) {
      // Some deployments return no token on register; log in right away.
      await login(phone, password);
      return;
    }
    await _storeSession(r, fallback);
    await _changed();
  }

  Future<void> login(String identifier, String password) async {
    if (demoMode) {
      if (user.isEmpty) {
        user = {
          'id': _uuid.v4(),
          'firstName': 'Demo',
          'phoneNumber': identifier,
        };
      }
      await _changed();
      return;
    }
    final isEmail = identifier.contains('@');
    final r = await api.login({
      if (isEmail) 'email': identifier else 'phoneNumber': identifier,
      'password': password,
    });
    await _storeSession(r, {'phoneNumber': identifier});
    if (token == null) throw ApiException('Login did not return a token.');
    await refreshWallet(silent: true);
    await _changed();
  }

  Future<void> logout() async {
    token = null;
    api.token = null;
    user = {};
    hasWallet = false;
    try {
      await _secure.delete(key: 'token');
    } catch (_) {}
    await _changed();
  }

  // Wallet
  int _toMinor(dynamic v) {
    if (v is num) return (v * 100).round();
    if (v is String) return ((double.tryParse(v) ?? 0) * 100).round();
    return 0;
  }

  Future<void> refreshWallet({bool silent = false}) async {
    if (demoMode) {
      notifyListeners();
      return;
    }
    try {
      final r = await api.myWallet();
      final m = r.map;
      walletMinor = _toMinor(m['balance']);
      remoteOfflineMinor = _toMinor(m['offlinePurseBalance']);
      currency = (m['currency'] ?? 'NGN').toString();
      hasWallet = true;
      await _changed();
    } on ApiException catch (e) {
      if (e.statusCode == 404) {
        hasWallet = false;
        notifyListeners();
      } else if (!silent) {
        rethrow;
      }
    }
  }

  Future<void> createWallet() async {
    if (demoMode) {
      hasWallet = true;
      await _changed();
      return;
    }
    await api.createWallet();
    await refreshWallet();
  }

  Future<void> _log(
    String kind,
    String title,
    int amountMinor, {
    bool ok = true,
  }) async {
    activity.insert(
      0,
      Activity(kind, title, amountMinor, DateTime.now(), ok: ok),
    );
    if (activity.length > 50) activity = activity.sublist(0, 50);
    await _changed();
  }

  /// Returns the recipient's display name.
  Future<String> lookupRecipient(String phone) async {
    if (demoMode) return 'Demo recipient ($phone)';
    final r = await api.lookupRecipient(phone);
    final m = r.map;
    final name = (m['name'] ?? m['fullName'] ?? '').toString();
    if (name.isNotEmpty) return name;
    final first = (m['firstName'] ?? '').toString();
    final last = (m['lastName'] ?? '').toString();
    final joined = '$first $last'.trim();
    return joined.isEmpty ? phone : joined;
  }

  Future<void> send(
    String phone,
    int amountMinor,
    String idempotencyKey,
  ) async {
    if (amountMinor > walletMinor && demoMode) {
      throw ApiException('Insufficient wallet balance.');
    }
    if (!demoMode) {
      await api.sendTransfer(phone, amountMinor / 100, idempotencyKey);
      await refreshWallet(silent: true);
    } else {
      walletMinor -= amountMinor;
    }
    await _log('send', 'Sent to $phone', -amountMinor);
  }

  /// Returns a checkout URL in live mode. In demo mode credits test money.
  Future<String?> fund(int amountMinor) async {
    if (demoMode) {
      walletMinor += amountMinor;
      await _log('fund', 'Added test money', amountMinor);
      return null;
    }
    final r = await api.fundWallet(amountMinor / 100);
    final url = r.map['checkoutUrl'] ?? r.map['authorizationUrl'];
    return url?.toString();
  }

  // Cards
  IssuedCard? cardByUid(String uid) {
    for (final c in cards) {
      if (c.uid == uid) return c;
    }
    return null;
  }

  /// Issues the tapped card. Always works locally; tries the API when live.
  /// Returns a note describing what happened remotely.
  Future<String> issueCard(String uid, {int startingPurseMinor = 0}) async {
    var note = 'Card issued on this device.';
    if (!demoMode) {
      try {
        try {
          await api.cardByTag(uid);
        } on ApiException catch (e) {
          if (e.statusCode != 404 && e.statusCode != 403) rethrow;
        }
        if (!hasWallet) await createWallet();
        final id = (user['id'] ?? user['userId'] ?? '').toString();
        await api.assignCard(id, uid);
        note = 'Card assigned to your account on the server.';
      } on ApiException catch (e) {
        note = e.isForbidden
            ? 'Server refused assignment (admin only). Card issued locally.'
            : 'Server unavailable (${e.message}). Card issued locally.';
      }
    }
    final existing = cardByUid(uid);
    if (existing == null) {
      cards.insert(
        0,
        IssuedCard(
          uid,
          'Eyo card ${cards.length + 1}',
          DateTime.now(),
          assignedRemote: note.startsWith('Card assigned'),
        ),
      );
    }
    if (startingPurseMinor > 0) ledger.topUp(uid, startingPurseMinor);
    await _log(
      'card',
      'Issued card ${uid.substring(0, uid.length.clamp(0, 8))}',
      0,
    );
    return note;
  }

  /// Moves test money from the wallet into a card's offline purse.
  Future<void> loadPurse(String uid, int amountMinor) async {
    if (!demoMode) {
      throw ApiException('Purse loading is only available in demo mode.');
    }
    if (amountMinor > walletMinor) {
      throw ApiException('Insufficient wallet balance.');
    }
    walletMinor -= amountMinor;
    ledger.topUp(uid, amountMinor);
    await _log('offline', 'Loaded offline purse', -amountMinor);
  }

  /// Merchant flow: debit the customer's card purse. Local first; the card
  /// write is best effort. Returns whether the card itself was updated.
  Future<({OfflineTx tx, bool cardWritten})> offlinePay(
    String uid,
    int amountMinor, {
    required bool writeToCard,
  }) async {
    final tx = ledger.debit(uid, amountMinor, merchant: displayName);
    var written = false;
    if (writeToCard) {
      try {
        final rec = CardRecord(ledger.balanceOf(uid), ledger.queue.length);
        written = await reader.writeRecord(uid, rec.encode());
      } catch (_) {
        written = false;
      }
    }
    await _log('offline', 'Offline payment received', amountMinor);
    await _changed();
    return (tx: tx, cardWritten: written);
  }

  // Sync
  Future<bool> get isOnline async {
    try {
      final r = await Connectivity().checkConnectivity();
      return !r.contains(ConnectivityResult.none);
    } catch (_) {
      return true;
    }
  }

  Future<String> syncOffline() async {
    if (syncing) return 'Sync already running';
    final pending = ledger.pending;
    if (pending.isEmpty) return 'Nothing to sync';
    syncing = true;
    notifyListeners();
    try {
      if (demoMode) {
        for (final t in pending) {
          t.synced = true;
        }
        lastSyncMessage = 'Synced ${pending.length} (demo)';
      } else {
        if (!deviceRegistered) {
          try {
            await api.registerDevice(deviceId, 'Eyo demo device', 'android');
            deviceRegistered = true;
          } on ApiException catch (e) {
            if (e.statusCode == 409) {
              deviceRegistered = true;
            } else {
              rethrow;
            }
          }
        }
        final r = await api.reconcile({
          'deviceId': deviceId,
          'transactions': pending
              .map((t) => t.toReconcileJson(deviceId))
              .toList(),
        });
        final rejected = rejectedIds(r.map);
        var accepted = 0;
        for (final t in pending) {
          if (rejected.contains(t.id)) continue;
          t.synced = true;
          accepted++;
        }
        lastSyncMessage = rejected.isEmpty
            ? 'Synced $accepted transactions'
            : 'Synced $accepted, ${rejected.length} rejected by server';
        await refreshWallet(silent: true);
      }
    } on ApiException catch (e) {
      lastSyncMessage = 'Sync failed: ${e.message}. Will retry.';
    } finally {
      syncing = false;
      await _changed();
    }
    return lastSyncMessage ?? '';
  }
}
