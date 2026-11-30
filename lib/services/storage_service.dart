import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Persistent storage engine using native Android SharedPreferences
/// via MethodChannel, with fallback to in-memory map on test runners.
class StorageService {
  static const MethodChannel _channel = MethodChannel('com.arthorb.trader/channel');
  static final Map<String, String> _memoryCache = {};

  static Future<void> setString(String key, String value) async {
    _memoryCache[key] = value;
    try {
      await _channel.invokeMethod('savePref', {'key': key, 'value': value});
    } catch (e) {
      debugPrint('[StorageService] Fallback to memory for $key: $e');
    }
  }

  static Future<String?> getString(String key, {String? defaultValue}) async {
    if (_memoryCache.containsKey(key)) {
      return _memoryCache[key];
    }
    try {
      final val = await _channel.invokeMethod<String>('getPref', {
        'key': key,
        'defaultValue': defaultValue,
      });
      if (val != null) {
        _memoryCache[key] = val;
        return val;
      }
    } catch (_) {
      debugPrint('[StorageService] Memory read fallback for $key');
    }
    return defaultValue;
  }

  static Future<void> setBool(String key, bool value) async {
    await setString(key, value ? 'true' : 'false');
  }

  static Future<bool> getBool(String key, {bool defaultValue = false}) async {
    final str = await getString(key, defaultValue: defaultValue ? 'true' : 'false');
    return str == 'true';
  }

  static Future<void> setInt(String key, int value) async {
    await setString(key, value.toString());
  }

  static Future<int> getInt(String key, {int defaultValue = 0}) async {
    final str = await getString(key, defaultValue: defaultValue.toString());
    return int.tryParse(str ?? '') ?? defaultValue;
  }

  static Future<void> setDouble(String key, double value) async {
    await setString(key, value.toString());
  }

  static Future<double> getDouble(String key, {double defaultValue = 0.0}) async {
    final str = await getString(key, defaultValue: defaultValue.toString());
    return double.tryParse(str ?? '') ?? defaultValue;
  }

  static Future<void> setJson(String key, dynamic object) async {
    await setString(key, jsonEncode(object));
  }

  static Future<dynamic> getJson(String key) async {
    final str = await getString(key);
    if (str == null || str.isEmpty) return null;
    try {
      return jsonDecode(str);
    } catch (_) {
      return null;
    }
  }

  static Future<void> remove(String key) async {
    _memoryCache.remove(key);
    try {
      await _channel.invokeMethod('removePref', {'key': key});
    } catch (_) {}
  }
}
