import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'certificate.dart';

String _text(Object? value) => value is String ? value.trim() : '';

class ModelChoice {
  const ModelChoice(this.id, this.provider, this.label, this.group);
  final String id;
  final String provider;
  final String label;
  final String group;
  Map<String, dynamic> get route => {
    'model': id,
    'model_provider': provider.isEmpty ? null : provider,
  };

  String get bare {
    final prefix = '@$provider:';
    return provider.isNotEmpty &&
            id.toLowerCase().startsWith(prefix.toLowerCase())
        ? id.substring(prefix.length)
        : id;
  }

  bool same(ModelChoice other) =>
      bare == other.bare && provider == other.provider;

  static ModelChoice? fromSession(Map<String, dynamic> session) {
    final id = _text(session['model']);
    if (id.isEmpty) return null;
    final provider = _text(session['model_provider']);
    return ModelChoice(id, provider, id, provider);
  }
}

class ModelCatalog {
  ModelCatalog(this.choices, this.active, this.defaultModel);
  final List<ModelChoice> choices;
  final String active;
  final String defaultModel;

  ModelChoice? resolve(ModelChoice? route) {
    if (route == null) return null;
    for (final candidate in choices) {
      if (candidate.same(route)) return candidate;
    }
    if (route.provider.isEmpty) {
      final found = choices.where(
        (c) => c.id == route.id || c.bare == route.id,
      );
      if (found.length == 1) return found.first;
      for (final candidate in found) {
        if (candidate.provider == active) return candidate;
      }
    }
    return null;
  }

  ModelChoice? get fallback => defaultModel.isEmpty
      ? null
      : resolve(ModelChoice(defaultModel, active, defaultModel, active)) ??
            resolve(ModelChoice(defaultModel, '', defaultModel, ''));

  factory ModelCatalog.parse(
    Map<String, dynamic> data, {
    List live = const [],
  }) {
    final active = _text(data['active_provider']);
    final defaultId = _text(data['default_model']);
    final choices = <(String, String), ModelChoice>{};
    final names = <String, String>{};

    void add(String provider, Object? entry, {bool realtime = false}) {
      var id = entry is Map<String, dynamic>
          ? _text(entry['id'])
          : _text(entry);
      if (id.isEmpty) return;
      final label = entry is Map<String, dynamic> ? _text(entry['label']) : '';
      // Mirror WebUI routing for named custom endpoints and portal models.
      if (realtime &&
          !id.startsWith('@') &&
          provider.isNotEmpty &&
          !const {
            'openrouter',
            'custom',
            'openai-codex',
          }.contains(provider.toLowerCase())) {
        id = '@$provider:$id';
      }
      final prefix = '@$provider:';
      if ((provider == 'custom' || provider.startsWith('custom:')) &&
          id.startsWith(prefix) &&
          id != defaultId) {
        id = id.substring(prefix.length);
      }
      if (id.isEmpty) return;
      final group = names[provider] ?? (provider.isEmpty ? 'WebUI' : provider);
      final item = ModelChoice(id, provider, label.isEmpty ? id : label, group);
      final key = (provider, item.bare);
      if (!choices.containsKey(key) ||
          (realtime &&
              id.startsWith('@') &&
              !choices[key]!.id.startsWith('@'))) {
        choices[key] = item;
      }
    }

    final groups = data['groups'];
    if (groups is List) {
      for (final group in groups.whereType<Map<String, dynamic>>()) {
        var provider = _text(group['provider_id']);
        if (provider == 'default') provider = '';
        final name = _text(group['provider']);
        if (name.isNotEmpty) names[provider] = name;
        for (final field in ['models', 'extra_models']) {
          final rows = group[field];
          if (rows is List) {
            for (final entry in rows) {
              add(provider, entry);
            }
          }
        }
      }
    }
    if (choices.isEmpty) {
      final badges = data['configured_model_badges'];
      if (badges is Map<String, dynamic>) {
        for (final entry in badges.entries) {
          final info = entry.value;
          if (info is Map<String, dynamic> &&
              !entry.key.startsWith('@') &&
              !entry.key.contains('/')) {
            add(_text(info['provider']), entry.key);
          }
        }
      }
      if (choices.isEmpty) add(active, defaultId);
    }
    for (final entry in live) {
      add(active, entry, realtime: true);
    }
    return ModelCatalog(
      choices.values.toList(growable: false),
      active,
      defaultId,
    );
  }
}

class ModelMemory {
  ModelMemory(Uri endpoint, String? profile)
    : key =
          _prefix +
          fingerprint(utf8.encode(jsonEncode([endpoint.toString(), profile])));
  static const _prefix = 'hermes.model.v1.';
  final String key;
  Future<ModelChoice?> read() async {
    final data = await SharedPreferencesAsync().getString(key);
    return data == null ? null : ModelChoice.fromSession(jsonDecode(data));
  }

  Future<void> write(ModelChoice model) =>
      SharedPreferencesAsync().setString(key, jsonEncode(model.route));
  static Future<void> clear() async {
    final prefs = SharedPreferencesAsync();
    for (final k in await prefs.getKeys()) {
      if (k.startsWith(_prefix)) await prefs.remove(k);
    }
  }
}

/// Session counters are cumulative snapshots, including any messages that
/// are outside the recent transcript. Never sum repeated SSE events.
class SessionUsage {
  const SessionUsage({
    this.input,
    this.output,
    this.reported,
    this.cacheRead,
    this.cacheWrite,
  });
  final int? input, output, reported, cacheRead, cacheWrite;
  int? get total =>
      reported ?? (input == null || output == null ? null : input! + output!);
  factory SessionUsage.fromSession(Map<String, dynamic> row) {
    int? count(String key) {
      final value = row[key];
      final n = value is int
          ? value
          : value is String
          ? int.tryParse(value)
          : null;
      return n != null && n >= 0 ? n : null;
    }

    return SessionUsage(
      input: count('input_tokens'),
      output: count('output_tokens'),
      reported: count('total_tokens'),
      cacheRead: count('cache_read_tokens'),
      cacheWrite: count('cache_write_tokens'),
    );
  }
}
