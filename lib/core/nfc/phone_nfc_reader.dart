import 'dart:async';

import 'package:flutter/services.dart';
import 'package:nfc_manager/nfc_manager.dart';
import 'package:nfc_manager/nfc_manager_android.dart';

import 'card_data.dart';
import 'card_reader.dart';

final _defaultKey = Uint8List.fromList(List.filled(6, 0xFF));

class PhoneNfcReader implements CardReader {
  Completer<void>? _cancel;

  @override
  ReaderKind get kind => ReaderKind.phone;
  @override
  String get name => 'Phone NFC';

  @override
  Future<bool> isAvailable() async {
    try {
      return await NfcManager.instance.checkAvailability() ==
          NfcAvailability.enabled;
    } catch (_) {
      return false;
    }
  }

  /// Runs [action] once when a tag is discovered, then stops the session.
  Future<T> _session<T>(Future<T> Function(NfcTag tag) action) async {
    final result = Completer<T>();
    final cancel = _cancel = Completer<void>();
    unawaited(
      cancel.future.then((_) {
        if (!result.isCompleted) {
          result.completeError(CardReaderException('Cancelled'));
        }
      }),
    );
    try {
      await NfcManager.instance.startSession(
        pollingOptions: {NfcPollingOption.iso14443},
        onDiscovered: (tag) async {
          if (result.isCompleted) return;
          try {
            result.complete(await action(tag));
          } catch (e) {
            result.completeError(e);
          }
        },
      );
    } on PlatformException catch (e) {
      throw phoneNfcError(e);
    }
    try {
      return await result.future.timeout(
        const Duration(seconds: 30),
        onTimeout: () => throw CardReaderException('No card detected'),
      );
    } finally {
      await NfcManager.instance.stopSession();
    }
  }

  @override
  Future<CardTap> readCard() {
    return _session<CardTap>((tag) async {
      final info = NfcTagAndroid.from(tag);
      if (info == null) throw CardReaderException('Unsupported tag');
      final uid = bytesToHex(info.id);
      Uint8List? rec;
      final mc = MifareClassicAndroid.from(tag);
      if (mc != null) {
        try {
          final ok = await mc.authenticateSectorWithKeyA(
            sectorIndex: CardRecord.block ~/ 4,
            key: _defaultKey,
          );
          if (ok) rec = await mc.readBlock(blockIndex: CardRecord.block);
        } catch (_) {
          rec = null;
        }
      }
      return CardTap(uid, rec);
    });
  }

  @override
  Future<bool> writeRecord(String uid, Uint8List data) {
    return _session<bool>((tag) async {
      final info = NfcTagAndroid.from(tag);
      if (info == null || bytesToHex(info.id) != uid) {
        throw CardReaderException('That is a different card');
      }
      final mc = MifareClassicAndroid.from(tag);
      if (mc == null) return false;
      try {
        final ok = await mc.authenticateSectorWithKeyA(
          sectorIndex: CardRecord.block ~/ 4,
          key: _defaultKey,
        );
        if (!ok) return false;
        await mc.writeBlock(blockIndex: CardRecord.block, data: data);
        return true;
      } catch (_) {
        return false;
      }
    });
  }

  @override
  Future<void> cancel() async {
    final c = _cancel;
    if (c != null && !c.isCompleted) c.complete();
    try {
      await NfcManager.instance.stopSession();
    } catch (_) {}
  }
}

/// Turns the nfc_manager platform error into a message the user can act on.
CardReaderException phoneNfcError(PlatformException e) {
  if (e.code == 'not_supported' || e.code == 'unavailable') {
    return CardReaderException(
      'This phone has no NFC. Connect the ACR122U',
      code: e.code,
    );
  }
  if (e.code == 'disabled') {
    return CardReaderException(
      'NFC is turned off. Enable it in Settings or connect the ACR122U',
      code: e.code,
    );
  }
  return CardReaderException(e.message ?? 'NFC error', code: e.code);
}
