import 'dart:convert';

import 'package:uuid/uuid.dart';

class InsufficientFundsException implements Exception {
  InsufficientFundsException(this.available, this.requested);
  final int available;
  final int requested;
  @override
  String toString() => 'Insufficient offline balance';
}

/// A payment captured offline, waiting to be reconciled with the server.
class OfflineTx {
  OfflineTx({
    required this.id,
    required this.cardUid,
    required this.amountMinor,
    required this.createdAt,
    required this.signature,
    this.synced = false,
    this.merchant = '',
  });

  final String id;
  final String cardUid;
  final int amountMinor;
  final DateTime createdAt;
  final String signature;
  final String merchant;
  bool synced;

  Map<String, dynamic> toJson() => {
    'id': id,
    'cardUid': cardUid,
    'amountMinor': amountMinor,
    'createdAt': createdAt.toIso8601String(),
    'signature': signature,
    'merchant': merchant,
    'synced': synced,
  };

  factory OfflineTx.fromJson(Map<String, dynamic> j) => OfflineTx(
    id: j['id'] as String,
    cardUid: j['cardUid'] as String,
    amountMinor: j['amountMinor'] as int,
    createdAt: DateTime.parse(j['createdAt'] as String),
    signature: j['signature'] as String? ?? '',
    merchant: j['merchant'] as String? ?? '',
    synced: j['synced'] as bool? ?? false,
  );

  /// Tolerant payload for POST /offline/reconcile (schema is undocumented),
  /// so common field aliases are included.
  Map<String, dynamic> toReconcileJson(String deviceId) => {
    'transactionId': id,
    'id': id,
    'deviceId': deviceId,
    'cardNumber': cardUid,
    'tagNumber': cardUid,
    'amount': amountMinor / 100,
    'amountMinor': amountMinor,
    'currency': 'NGN',
    'timestamp': createdAt.toIso8601String(),
    'signature': signature,
  };
}

/// Local offline purse ledger. Balances are held per card UID in minor units.
class OfflineLedger {
  OfflineLedger({Map<String, int>? purses, List<OfflineTx>? queue})
    : purses = purses ?? {},
      queue = queue ?? [];

  final Map<String, int> purses;
  final List<OfflineTx> queue;

  int balanceOf(String uid) => purses[uid] ?? 0;
  int get totalBalance => purses.values.fold(0, (a, b) => a + b);
  List<OfflineTx> get pending => queue.where((t) => !t.synced).toList();

  void topUp(String uid, int amountMinor) {
    if (amountMinor <= 0) throw ArgumentError('Amount must be positive');
    purses[uid] = balanceOf(uid) + amountMinor;
  }

  /// Debits the card purse and queues a transaction. Rejects overdraft.
  OfflineTx debit(
    String uid,
    int amountMinor, {
    String merchant = '',
    DateTime? now,
  }) {
    if (amountMinor <= 0) throw ArgumentError('Amount must be positive');
    final available = balanceOf(uid);
    if (amountMinor > available) {
      throw InsufficientFundsException(available, amountMinor);
    }
    purses[uid] = available - amountMinor;
    final id = const Uuid().v4();
    final ts = now ?? DateTime.now();
    final tx = OfflineTx(
      id: id,
      cardUid: uid,
      amountMinor: amountMinor,
      createdAt: ts,
      merchant: merchant,
      signature: signTx(id, uid, amountMinor, ts),
    );
    queue.add(tx);
    return tx;
  }

  /// Demo-grade integrity tag (not a cryptographic signature).
  static String signTx(String id, String uid, int amount, DateTime ts) {
    var h = 0x811C9DC5;
    for (final b in utf8.encode(
      '$id|$uid|$amount|${ts.millisecondsSinceEpoch}|eyo-demo',
    )) {
      h ^= b;
      h = (h * 0x01000193) & 0xFFFFFFFF;
    }
    return h.toRadixString(16).padLeft(8, '0');
  }

  Map<String, dynamic> toJson() => {
    'purses': purses,
    'queue': queue.map((t) => t.toJson()).toList(),
  };

  factory OfflineLedger.fromJson(Map<String, dynamic> j) => OfflineLedger(
    purses: ((j['purses'] as Map?) ?? {}).map(
      (k, v) => MapEntry(k as String, v as int),
    ),
    queue: ((j['queue'] as List?) ?? [])
        .map((e) => OfflineTx.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList(),
  );
}

/// Idempotency key for transfers: one fresh UUID v4 per send attempt.
String newIdempotencyKey() => const Uuid().v4();
