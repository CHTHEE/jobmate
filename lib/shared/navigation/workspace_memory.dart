import 'package:material_ui/material_ui.dart';

/// In-memory display data and view state for one authenticated session.
class WorkspaceMemory extends ChangeNotifier {
  WorkspaceMemory({
    required String? Function() actor,
    DateTime Function()? now,
    this.discardOnFailure,
  }) : _actor = actor,
       _now = now ?? DateTime.now,
       _owner = actor();

  final String? Function() _actor;
  final DateTime Function() _now;
  final bool Function(Object)? discardOnFailure;
  String? _owner;
  int _revision = 0;
  int _sessionRevision = 0;
  int get revision => _revision;
  int get sessionRevision => _sessionRevision;
  bool get _current => _owner != null && _owner == _actor();
  String? get actorId => _current ? _owner : null;
  Object? observedAccess(String scope) => _current ? _permissions[scope] : null;
  final _permissions = <String, Object?>{};
  final _compactSidebarRoles = <String>{};
  final _values = <Object, (Object, DateTime)>{};
  final _requests = <Object, Future<Object>>{};
  final _views = <String, WorkspaceView>{};
  final _warmed = <String>{};
  int? _warmingRevision;

  WorkspaceView? view(String path) =>
      _current ? _views.putIfAbsent(path, WorkspaceView.new) : null;

  bool compactSidebarFor(String role) =>
      _current && _compactSidebarRoles.contains(role);

  void toggleCompactSidebar(String role) {
    if (!_current) return;
    if (!_compactSidebarRoles.remove(role)) _compactSidebarRoles.add(role);
  }

  void reset() {
    final actor = _actor();
    if (_owner != actor) _compactSidebarRoles.clear();
    _owner = actor;
    _sessionRevision++;
    _permissions.clear();
    _clear();
  }

  void _clear() {
    _revision++;
    _values.clear();
    _requests.clear();
    _views.clear();
    _warmed.clear();
    notifyListeners();
  }

  /// Feed this only with the result of an existing live access check.
  bool observeAccess(String scope, Object? value) {
    if (!_current) return false;
    final changed =
        _permissions.containsKey(scope) && _permissions[scope] != value;
    _permissions[scope] = value;
    if (changed) _clear();
    return changed;
  }

  T? peek<T extends Object>(Object key, {Duration? maxAge}) {
    if (!_current) return null;
    final entry = _values[key];
    if (entry == null ||
        (maxAge != null && _now().difference(entry.$2) >= maxAge)) {
      return null;
    }
    return entry.$1 as T;
  }

  /// Keys include the role, dataset, and any query/record scope.
  Future<T> read<T extends Object>(
    Object key,
    Future<T> Function() fetch, {
    Duration freshFor = Duration.zero,
    bool storeResult = true,
  }) async {
    if (!_current) throw StateError('The workspace session changed.');
    final pending = _requests[key];
    if (pending != null) return (await pending) as T;
    final cached = storeResult && freshFor > Duration.zero
        ? peek<T>(key, maxAge: freshFor)
        : null;
    if (cached != null) return cached;
    final revision = _revision;
    Future<T> readReplacement() async =>
        peek<T>(key) ?? await read(key, fetch, storeResult: storeResult);
    late final Future<T> request;
    request = Future<T>.microtask(() async {
      try {
        if (!_current || revision != _revision) {
          throw StateError('The workspace session changed.');
        }
        if (!identical(_requests[key], request)) {
          return await readReplacement();
        }
        final result = await fetch();
        if (!_current || revision != _revision) {
          throw StateError('The workspace session changed.');
        }
        if (!identical(_requests[key], request)) {
          return await readReplacement();
        }
        if (storeResult) {
          _values.remove(key);
          _values[key] = (result, _now());
          if (_values.length > 32) _values.remove(_values.keys.first);
        }
        return result;
      } catch (error) {
        if (identical(_requests[key], request) &&
            discardOnFailure?.call(error) == true) {
          _values.remove(key);
        }
        rethrow;
      } finally {
        if (identical(_requests[key], request)) _requests.remove(key);
      }
    });
    _requests[key] = request;
    return request;
  }

  void invalidate(bool Function(Object) matches) {
    _values.removeWhere((key, _) => matches(key));
    _requests.removeWhere((key, _) => matches(key));
  }

  /// Only one warm-up batch at a time. Each step settles before the next starts.
  Future<void> warm(String name, List<Future<void> Function()> steps) async {
    if (!_current || _warmingRevision == _revision || !_warmed.add(name)) {
      return;
    }
    final revision = _revision;
    _warmingRevision = revision;
    try {
      for (final step in steps) {
        if (!_current || revision != _revision) return;
        try {
          await step();
        } catch (_) {
          // Foreground routes retain their own error and retry handling.
        }
      }
    } finally {
      if (_warmingRevision == revision) _warmingRevision = null;
    }
  }
}

class WorkspaceView {
  final bucket = PageStorageBucket();
  Object? fields;
}

class WorkspaceViewScope extends InheritedWidget {
  const WorkspaceViewScope({
    super.key,
    required this.view,
    required super.child,
  });

  final WorkspaceView view;

  static WorkspaceView? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<WorkspaceViewScope>()?.view;

  @override
  bool updateShouldNotify(WorkspaceViewScope oldWidget) =>
      view != oldWidget.view;
}
