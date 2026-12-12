import 'dart:typed_data';

class CardReaderException implements Exception {
  CardReaderException(this.message, {this.code});
  final String message;

  /// Native error code (for example usb_io, claim_failed), if any.
  final String? code;
  @override
  String toString() => code == null ? message : '$message [$code]';
}

class CardTap {
  CardTap(this.uid, this.record, {this.recordError});
  final String uid;

  /// Why [record] is null (for example authentication failed), if known.
  final String? recordError;

  /// Raw 16-byte block read from the card, or null if unreadable.
  final Uint8List? record;
}

enum ReaderKind { usb, phone }

abstract class CardReader {
  ReaderKind get kind;
  String get name;

  /// Whether this reader can be used now (hardware present / permission).
  Future<bool> isAvailable();

  /// Waits for a card and returns its UID plus the Eyo record block if readable.
  Future<CardTap> readCard();

  /// Writes the 16 byte record to the card block. Returns false if unsupported.
  Future<bool> writeRecord(String uid, Uint8List data);

  /// Cancels any pending read.
  Future<void> cancel();
}
