import 'dart:typed_data';
import 'package:crypto/crypto.dart';

/// RFC 6238 standard Time-based One-Time Password (TOTP) generator
/// Computes dynamic 6-digit authentication token on-device using HMAC-SHA1.
class TotpService {
  static const String _base32Chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

  /// Generates the current 6-digit TOTP code for Angel One authentication
  static String generateTotp(String base32Secret) {
    if (base32Secret.trim().isEmpty) return '';
    try {
      final cleanSecret = base32Secret.toUpperCase().replaceAll(' ', '').replaceAll('-', '');
      final keyBytes = _base32Decode(cleanSecret);
      if (keyBytes.isEmpty) return '';

      final epochSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final timeStep = epochSeconds ~/ 30; // 30-second time interval

      final timeBytes = Uint8List(8);
      var temp = timeStep;
      for (var i = 7; i >= 0; i--) {
        timeBytes[i] = temp & 0xFF;
        temp >>= 8;
      }

      final hmac = Hmac(sha1, keyBytes);
      final digest = hmac.convert(timeBytes);
      final hashBytes = digest.bytes;

      final offset = hashBytes[hashBytes.length - 1] & 0x0F;
      final binary = ((hashBytes[offset] & 0x7F) << 24) |
          ((hashBytes[offset + 1] & 0xFF) << 16) |
          ((hashBytes[offset + 2] & 0xFF) << 8) |
          (hashBytes[offset + 3] & 0xFF);

      final otp = binary % 1000000;
      return otp.toString().padLeft(6, '0');
    } catch (_) {
      return '';
    }
  }

  /// Calculates remaining validity in seconds (0-29s) for the current 30s window
  static int getRemainingSeconds() {
    final epochSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return 30 - (epochSeconds % 30);
  }

  static Uint8List _base32Decode(String input) {
    var clean = input.replaceAll('=', '');
    var bits = 0;
    var value = 0;
    final output = <int>[];

    for (var i = 0; i < clean.length; i++) {
      final index = _base32Chars.indexOf(clean[i]);
      if (index == -1) continue;
      value = (value << 5) | index;
      bits += 5;
      if (bits >= 8) {
        output.add((value >> (bits - 8)) & 0xFF);
        bits -= 8;
      }
    }
    return Uint8List.fromList(output);
  }
}
