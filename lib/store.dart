import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ui.dart';

/// Orange, like the call-to-action buttons on the portfolio site.
const kDefaultAccent = Color(0xFFE8590C);

enum AppThemeMode {
  system('System'),
  light('Light'),
  dark('Dark'),
  black('Black');

  const AppThemeMode(this.label);
  final String label;

  ThemeMode get material => switch (this) {
        AppThemeMode.system => ThemeMode.system,
        AppThemeMode.light => ThemeMode.light,
        _ => ThemeMode.dark,
      };
}

String dayKey(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Everything that survives closing the app: settings, which photos you kept,
/// which are in Trash or "Sort later", scan results, stats and recovery copies.
class AppStore extends ChangeNotifier {
  AppStore._(this._prefs) {
    seed = Color(_prefs.getInt('seed') ?? kDefaultAccent.toARGB32());
    final m = _prefs.getInt('mode') ?? 0;
    mode = (m >= 0 && m < AppThemeMode.values.length)
        ? AppThemeMode.values[m]
        : AppThemeMode.system;
    haptics = _prefs.getBool('haptics') ?? true;
    // Android deletes are permanent, so a recovery copy is on by default there.
    recoveryOn = _prefs.getBool('recoveryOn') ?? Platform.isAndroid;
    goal = _prefs.getInt('goal') ?? 20;

    kept = (_prefs.getStringList('kept') ?? []).toSet();
    later = (_prefs.getStringList('later') ?? []).toSet();
    trashIds = _prefs.getStringList('trash') ?? [];

    reviewed = _prefs.getInt('reviewed') ?? 0;
    deletedCount = _prefs.getInt('deletedCount') ?? 0;
    freedBytes = _prefs.getInt('freedBytes') ?? 0;

    hashes = _map('hashes').map((k, v) => MapEntry(k, (v as num).toInt()));
    daily = _map('daily').map((k, v) => MapEntry(k, (v as num).toInt()));
    quality = _map('quality').map((k, v) =>
        MapEntry(k, (v as List).map((e) => (e as num).toDouble()).toList()));

    final raw = _prefs.getString('recovery');
    if (raw != null) {
      try {
        recovery = (jsonDecode(raw) as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      } catch (_) {}
    }
  }

  static Future<AppStore> load() async =>
      AppStore._(await SharedPreferences.getInstance());

  final SharedPreferences _prefs;

  Map<String, dynamic> _map(String key) {
    final raw = _prefs.getString(key);
    if (raw == null) return {};
    try {
      return Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } catch (_) {
      return {};
    }
  }

  // ---- settings ----
  late Color seed;
  late AppThemeMode mode;
  late bool haptics;
  late bool recoveryOn;
  late int goal;

  Future<void> setSeed(Color c) async {
    seed = c;
    notifyListeners();
    await _prefs.setInt('seed', c.toARGB32());
  }

  Future<void> setMode(AppThemeMode m) async {
    mode = m;
    notifyListeners();
    await _prefs.setInt('mode', m.index);
  }

  Future<void> setHaptics(bool v) async {
    haptics = v;
    notifyListeners();
    await _prefs.setBool('haptics', v);
  }

  Future<void> setRecoveryOn(bool v) async {
    recoveryOn = v;
    notifyListeners();
    await _prefs.setBool('recoveryOn', v);
  }

  Future<void> setGoal(int v) async {
    goal = v;
    notifyListeners();
    await _prefs.setInt('goal', v);
  }

  /// For code that changes lists in place and wants listeners to refresh.
  void touch() => notifyListeners();

  // ---- decisions ----
  late Set<String> kept;
  late Set<String> later;
  late List<String> trashIds;

  Future<void> saveDecisions() async {
    await _prefs.setStringList('kept', kept.toList());
    await _prefs.setStringList('later', later.toList());
    await _prefs.setStringList('trash', trashIds);
  }

  Future<void> clearKept() async {
    kept.clear();
    await saveDecisions();
    notifyListeners();
  }

  // ---- scan memory ----
  Map<String, int> hashes = {};
  Map<String, List<double>> quality = {}; // id -> [sharpness, brightness]

  Future<void> saveHashes() => _prefs.setString('hashes', jsonEncode(hashes));
  Future<void> saveQuality() => _prefs.setString('quality', jsonEncode(quality));

  Future<void> clearScanMemory() async {
    hashes.clear();
    quality.clear();
    notifyListeners();
    await _prefs.remove('hashes');
    await _prefs.remove('quality');
  }

  // ---- stats ----
  int reviewed = 0;
  int deletedCount = 0;
  int freedBytes = 0;
  Map<String, int> daily = {};

  int get todayCount => daily[dayKey(DateTime.now())] ?? 0;

  /// Consecutive days (ending today, or yesterday if today isn't done yet)
  /// on which you reached your daily goal.
  int get streak {
    var day = DateTime.now();
    if ((daily[dayKey(day)] ?? 0) < goal) {
      day = DateTime(day.year, day.month, day.day - 1);
    }
    var n = 0;
    while ((daily[dayKey(day)] ?? 0) >= goal) {
      n++;
      day = DateTime(day.year, day.month, day.day - 1);
    }
    return n;
  }

  /// [n] photos/videos decided today (negative to take one back on undo).
  Future<void> recordCleared(int n) async {
    final key = dayKey(DateTime.now());
    final today = (daily[key] ?? 0) + n;
    daily[key] = today < 0 ? 0 : today;
    reviewed = (reviewed + n) < 0 ? 0 : reviewed + n;
    if (daily.length > 60) {
      final keys = daily.keys.toList()..sort();
      for (final k in keys.take(daily.length - 60)) {
        daily.remove(k);
      }
    }
    notifyListeners();
    await _prefs.setString('daily', jsonEncode(daily));
    await _prefs.setInt('reviewed', reviewed);
  }

  Future<void> recordDeleted(int count, int bytes) async {
    deletedCount += count;
    freedBytes += bytes;
    notifyListeners();
    await _prefs.setInt('deletedCount', deletedCount);
    await _prefs.setInt('freedBytes', freedBytes);
  }

  // ---- recovery copies (see recovery.dart) ----
  List<Map<String, dynamic>> recovery = [];

  Future<void> saveRecovery() async {
    await _prefs.setString('recovery', jsonEncode(recovery));
    notifyListeners();
  }
}

ThemeData buildTheme(AppStore store, Brightness brightness) => buildAppTheme(
      store.seed,
      brightness,
      black: store.mode == AppThemeMode.black,
    );
