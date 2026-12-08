import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/platform/native_bridge.dart';

/// A built-in dock button. Page buttons switch the launcher PageView, the rest open apps/actions.
class BuiltinDockItem {
  const BuiltinDockItem(this.id, this.icon, this.label, {this.page});

  final String id;
  final IconData icon;
  final String label;

  /// PageView page (1 = car + instruments, 2 = health, 3 = journal); null for apps/actions.
  final int? page;
}

/// Everything that can go between «Главная» (always first) and «Настройки» (always last).
const builtinDockItems = <BuiltinDockItem>[
  BuiltinDockItem('navigator', Icons.navigation_rounded, 'Навигатор'),
  BuiltinDockItem('music', Icons.music_note_rounded, 'Музыка'),
  BuiltinDockItem('youtube', Icons.smart_display_rounded, 'YouTube'),
  BuiltinDockItem('voice', Icons.mic_rounded, 'Голос'),
  // «Приборы» merged into «Авто»: a stored 'gauges' id is mapped to 'car' on load.
  BuiltinDockItem('car', Icons.speed_rounded, 'Авто', page: 1),
  BuiltinDockItem('health', Icons.monitor_heart_rounded, 'Состояние', page: 2),
  BuiltinDockItem('journal', Icons.insights_rounded, 'Журнал', page: 3),
];

BuiltinDockItem? builtinDockItem(String id) {
  for (final b in builtinDockItems) {
    if (b.id == id) return b;
  }
  return null;
}

/// Ids of installed apps are stored as `app:<package>:<label>`.
class AppDockItem {
  const AppDockItem(this.package, this.label);

  final String package;
  final String label;

  String get id => 'app:$package:$label';

  static AppDockItem? parse(String id) {
    if (!id.startsWith('app:')) return null;
    final rest = id.substring(4);
    final i = rest.indexOf(':');
    return i < 0 ? AppDockItem(rest, rest) : AppDockItem(rest.substring(0, i), rest.substring(i + 1));
  }
}

String dockItemLabel(String id) => builtinDockItem(id)?.label ?? AppDockItem.parse(id)?.label ?? id;

/// Dock layout shared by the dock and the editor; stored natively (SharedPreferences "dock").
class DockConfig extends ChangeNotifier {
  DockConfig._();

  static final instance = DockConfig._();

  static const defaults = ['navigator', 'music', 'youtube', 'voice'];

  List<String> _items = defaults;
  bool _loaded = false;

  List<String> get items => _items;
  bool get isDefault => _listEquals(_items, defaults);

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final json = await NativeBridge.dockItems();
    if (json == null) return;
    try {
      final list = (jsonDecode(json) as List)
          .whereType<String>()
          .map((id) => id == 'gauges' ? 'car' : id)
          .where(_valid)
          .toSet()
          .toList();
      _items = list;
      notifyListeners();
    } catch (_) {
      // Broken value: keep defaults.
    }
  }

  Future<void> set(List<String> items) async {
    _items = List.unmodifiable(items);
    notifyListeners();
    await NativeBridge.setDockItems(jsonEncode(_items));
  }

  Future<void> reset() async {
    _items = defaults;
    notifyListeners();
    await NativeBridge.setDockItems(null);
  }

  static bool _valid(String id) => builtinDockItem(id) != null || AppDockItem.parse(id) != null;

  static bool _listEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Icon of an installed app (PNG from Android), cached for the app's lifetime.
class AppIcon extends StatelessWidget {
  const AppIcon(this.package, {super.key, required this.size});

  final String package;
  final double size;

  static final _cache = <String, Future<Uint8List?>>{};

  @override
  Widget build(BuildContext context) {
    final future = _cache.putIfAbsent(package, () => NativeBridge.appIcon(package, size: 144));
    return SizedBox.square(
      dimension: size,
      child: FutureBuilder<Uint8List?>(
        future: future,
        builder: (context, snap) {
          final bytes = snap.data;
          if (bytes == null) {
            return Icon(Icons.apps_rounded, size: size * 0.8, color: Colors.white54);
          }
          return Image.memory(bytes, width: size, height: size, filterQuality: FilterQuality.medium, gaplessPlayback: true);
        },
      ),
    );
  }
}
