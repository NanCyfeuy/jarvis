import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

/// Slow on purpose: it is the price of every guess for who gets hold of a hash.
const kPinRounds = 100000;

/// PBKDF2 with HMAC-SHA256 and one block, which is 32 bytes.
@visibleForTesting
Uint8List stretch(List<int> secret, List<int> salt, int rounds) {
  final hmac = Hmac(sha256, secret);
  var block = hmac.convert([...salt, 0, 0, 0, 1]).bytes;
  final result = Uint8List.fromList(block);
  for (var round = 1; round < rounds; round++) {
    block = hmac.convert(block).bytes;
    for (var index = 0; index < result.length; index++) {
      result[index] ^= block[index];
    }
  }
  return result;
}

typedef _Job = ({String pin, Uint8List salt, int rounds});

Uint8List _stretchPin(_Job job) =>
    stretch(utf8.encode(job.pin), job.salt, job.rounds);

/// Away from the thread that draws, when it takes long enough to be felt.
Future<Uint8List> _run(_Job job) => job.rounds < 1000
    ? Future.value(_stretchPin(job))
    : compute(_stretchPin, job);

/// `rounds$salt$hash`, with a new salt each time.
Future<String> hashPin(String pin, {int rounds = kPinRounds}) async {
  final random = Random.secure();
  final salt = Uint8List.fromList([
    for (var index = 0; index < 16; index++) random.nextInt(256),
  ]);
  final hash = await _run((pin: pin, salt: salt, rounds: rounds));
  return '$rounds\$${base64Encode(salt)}\$${base64Encode(hash)}';
}

Future<bool> isPin(String pin, String stored) async {
  final parts = stored.split(r'$');
  final rounds = int.tryParse(parts.first);
  if (parts.length != 3 || rounds == null) {
    return false;
  }
  final expected = base64Decode(parts[2]);
  final hash = await _run((
    pin: pin,
    salt: base64Decode(parts[1]),
    rounds: rounds,
  ));
  var difference = hash.length ^ expected.length;
  for (var index = 0; index < min(hash.length, expected.length); index++) {
    difference |= hash[index] ^ expected[index];
  }
  return difference == 0;
}
