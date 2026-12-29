import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

/// Encrypted on-device copy of recent API responses, so screens can show the
/// last known data right after the app is reopened. The key lives in secure
/// storage. Every failure is ignored: the app simply loads from the server.
class OfflineCache {
  OfflineCache._();
  static final OfflineCache instance = OfflineCache._();

  static const _keyName = 'offline_cache_key';
  static const _secure = FlutterSecureStorage();
  final _cipher = AesGcm.with256bits();

  File? _file;
  SecretKey? _key;
  Timer? _saveTimer;
  int _generation = 0;
  Future<void> _queue = Future.value();

  bool get enabled => _file != null;

  /// Opens the cache and returns what was saved earlier.
  Future<List<Map<String, dynamic>>> open() async {
    if (kIsWeb) return const [];
    try {
      final dir = await getApplicationSupportDirectory();
      var encoded = await _secure.read(key: _keyName);
      if (encoded == null) {
        final fresh = await _cipher.newSecretKey();
        encoded = base64Encode(await fresh.extractBytes());
        await _secure.write(key: _keyName, value: encoded);
      }
      _key = SecretKey(base64Decode(encoded));
      _file = File('${dir.path}/offline_cache.bin');
      if (!await _file!.exists()) return const [];
      final box = SecretBox.fromConcatenation(
        await _file!.readAsBytes(),
        nonceLength: _cipher.nonceLength,
        macLength: _cipher.macAlgorithm.macLength,
      );
      final clear = await _cipher.decrypt(box, secretKey: _key!);
      return (jsonDecode(utf8.decode(clear)) as List)
          .cast<Map<String, dynamic>>();
    } catch (_) {
      return const [];
    }
  }

  /// Saves shortly after the last change, so a burst of requests writes once.
  void scheduleSave(List<Map<String, dynamic>> Function() snapshot) {
    if (!enabled) return;
    _saveTimer?.cancel();
    final generation = _generation;
    _saveTimer = Timer(const Duration(seconds: 2), () {
      _queue = _queue.then((_) => _save(snapshot, generation));
    });
  }

  Future<void> _save(
    List<Map<String, dynamic>> Function() snapshot,
    int generation,
  ) async {
    if (generation != _generation) return;
    try {
      final box = await _cipher.encrypt(
        utf8.encode(jsonEncode(snapshot())),
        secretKey: _key!,
      );
      if (generation != _generation) return;
      await _file!.writeAsBytes(box.concatenation(), flush: true);
    } catch (_) {}
  }

  /// Removes saved data, for example on logout or when the user changes.
  Future<void> clear() {
    _generation++;
    _saveTimer?.cancel();
    if (!enabled) return Future.value();
    return _queue = _queue.then((_) async {
      try {
        if (await _file!.exists()) await _file!.delete();
      } catch (_) {}
    });
  }
}
