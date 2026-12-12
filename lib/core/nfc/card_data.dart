import 'dart:typed_data';

/// 16-byte record stored in MIFARE Classic block 4:
/// "EYO1" | balance int32 BE | counter int32 BE | checksum int16 BE.
class CardRecord {
  CardRecord(this.balanceMinor, this.counter);
  final int balanceMinor;
  final int counter;

  static const block = 4;
  static const magic = [0x45, 0x59, 0x4F, 0x31];

  Uint8List encode() {
    final b = ByteData(16);
    for (var i = 0; i < 4; i++) {
      b.setUint8(i, magic[i]);
    }
    b.setInt32(4, balanceMinor);
    b.setInt32(8, counter);
    final bytes = b.buffer.asUint8List();
    b.setUint16(12, _sum(bytes, 12));
    return b.buffer.asUint8List();
  }

  static CardRecord? decode(Uint8List? bytes) {
    if (bytes == null || bytes.length != 16) return null;
    for (var i = 0; i < 4; i++) {
      if (bytes[i] != magic[i]) return null;
    }
    final b = ByteData.sublistView(bytes);
    if (b.getUint16(12) != _sum(bytes, 12)) return null;
    return CardRecord(b.getInt32(4), b.getInt32(8));
  }

  static int _sum(Uint8List bytes, int n) {
    var s = 0;
    for (var i = 0; i < n; i++) {
      s = (s + bytes[i] * (i + 1)) & 0xFFFF;
    }
    return s;
  }
}

String bytesToHex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase();
