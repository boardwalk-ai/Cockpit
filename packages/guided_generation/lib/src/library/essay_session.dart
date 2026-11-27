import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models.dart';
import 'library_api.dart';

enum EssayLockState { none, holding, lost }

/// This app session's hold on the essay being edited: a lease on the server,
/// renewed every 30 seconds, let go on leaving. If another device takes it
/// over (or a save is refused), the session is "lost" and stops saving.
class EssaySession extends ChangeNotifier {
  EssaySession(this._api, {String? holder, String? device})
      : holder = holder ?? newDocumentId(),
        device = device ?? deviceLabel();

  final LibraryApi _api;

  /// This session, as the lock knows it.
  final String holder;
  final String device;

  static const heartbeat = Duration(seconds: 30);

  String? _docId;
  EssayLockState _state = EssayLockState.none;
  String? _lostMessage;
  Timer? _beat;
  bool _disposed = false;

  String? get docId => _docId;
  EssayLockState get state => _state;
  String? get lostMessage => _lostMessage;
  bool get lost => _state == EssayLockState.lost;

  /// Takes (or with [takeOver], takes over) the lock on [id]. Offline, it
  /// keeps trying on the heartbeat; refused, the session is lost.
  Future<void> hold(String id, {String mode = 'guided', bool takeOver = false}) async {
    if (_docId != id) {
      await release();
      _docId = id;
    }
    _state = EssayLockState.holding;
    _lostMessage = null;
    _beat ??= Timer.periodic(heartbeat, (_) => _renew());
    _notify();
    await _renew(mode: mode, takeOver: takeOver);
  }

  Future<void> _renew({String mode = 'guided', bool takeOver = false}) async {
    final id = _docId;
    if (id == null || _state != EssayLockState.holding) return;
    try {
      await _api.lock(id, holder: holder, mode: mode, device: device, takeOver: takeOver);
    } on EssayLockedException catch (e) {
      lose(e.message);
    } on Object {
      // Offline or the server's away: try again on the next beat.
    }
  }

  /// Another device has it now: stop saving here.
  void lose(String message) {
    if (_state == EssayLockState.lost) return;
    _beat?.cancel();
    _beat = null;
    _state = EssayLockState.lost;
    _lostMessage = message;
    _notify();
  }

  /// Lets go of the lock (leaving the essay).
  Future<void> release() async {
    _beat?.cancel();
    _beat = null;
    final id = _docId;
    final had = _state == EssayLockState.holding;
    _docId = null;
    _state = EssayLockState.none;
    _lostMessage = null;
    if (id != null && had) {
      try {
        await _api.unlock(id, holder);
      } on Object {
        // It lapses by itself.
      }
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _beat?.cancel();
    super.dispose();
  }
}

final essaySessionProvider = Provider<EssaySession>((ref) {
  final s = EssaySession(ref.watch(libraryApiProvider));
  ref.onDispose(s.dispose);
  return s;
}, dependencies: [libraryApiProvider]);

/// Pushes each saved Guided draft to its Library row, one save at a time
/// (the latest wins), and takes the lock once the row exists.
class LibrarySync {
  LibrarySync(this._api, this._session);

  final LibraryApi _api;
  final EssaySession _session;
  GuidedDraft? _pending;
  bool _busy = false;

  void push(GuidedDraft d) {
    if (d.documentId == null || _session.lost) return;
    _pending = d;
    if (!_busy) _run();
  }

  Future<void> _run() async {
    _busy = true;
    while (_pending != null) {
      final d = _pending!;
      _pending = null;
      final id = d.documentId!;
      try {
        final p = draftProgress(d);
        await _api.save(
          id: id,
          title: draftTitle(d),
          state: guidedState(d),
          wordCount: d.essay?.essay.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length ?? 0,
          citationStyle: d.document?.style ?? d.config?.citationStyle ?? 'none',
          mode: 'guided',
          status: p.status,
          step: p.step,
          holder: _session.holder,
        );
        if (_session.docId != id || _session.state != EssayLockState.holding) await _session.hold(id);
      } on EssayLockedException catch (e) {
        _session.lose(e.message);
      } on Object {
        // Offline: the next save carries everything.
      }
    }
    _busy = false;
  }
}

final librarySyncProvider = Provider<LibrarySync>(
  (ref) => LibrarySync(ref.watch(libraryApiProvider), ref.watch(essaySessionProvider)),
  dependencies: [libraryApiProvider, essaySessionProvider],
);
