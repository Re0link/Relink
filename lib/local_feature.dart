import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum LocalFeature {
  voiceInput;

  static final _store = SharedPreferencesAsync();

  String get _key => 'relink.plugin.$name.enabled';
  Future<bool> enabled() async {
    try {
      return await _store.getBool(_key) ?? true;
    } on MissingPluginException {
      return true;
    }
  }

  Future<void> setEnabled(bool value) => _store.setBool(_key, value);
}
