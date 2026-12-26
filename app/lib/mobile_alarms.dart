import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'costs.dart';
import 'hazards.dart';

// Only alert text crosses the platform channel. Reuse the authenticated SSE
// session, including in the background; never store the operator token.
class MobileAlarms {
  static const _channel = MethodChannel('monitor_listrik/alerts');
  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  final status = ValueNotifier<String>('starting');
  AlarmLatch _latch = AlarmLatch();
  BudgetLatch _budget = BudgetLatch();
  int _session = 0;
  bool _running = false;
  MonitorState? _latest;
  (bool, String, String)? _last;

  Future<void> start() async {
    if (!supported) return;
    final session = ++_session;
    status.value = 'starting';
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'resume' &&
          session == _session &&
          status.value != 'starting') {
        await _activate(session, false);
      }
    });
    await _activate(session, true);
  }

  Future<void> _activate(int session, bool ask) async {
    try {
      final result = await _channel.invokeMethod<String>('start', ask);
      if (session != _session) return;
      final wasRunning = _running;
      _running = result == 'on' || result == 'quiet';
      status.value = result ?? 'error';
      if (_running && !wasRunning) {
        _latch = AlarmLatch();
        _last = null;
        update(_latest);
      }
    } on PlatformException {
      if (session == _session) status.value = 'error';
    }
  }

  void update(MonitorState? state) {
    if (!supported) return;
    _latest = state;
    if (!_running) return;
    final billing = state?.online == true ? state?.billing : null;
    final previous = _budget.active;
    final notify = _budget.update(billing);
    if (notify || previous != _budget.active) {
      unawaited(
        _send('budget', {
          'title': notify ? budgetTitle(billing!) : '',
          'detail': notify ? budgetDetail(billing!) : '',
        }),
      );
    }
    if (state?.online != true) _latch = AlarmLatch();
    final risk = state == null ? Hazards.clear : Hazards.from(state);
    final ring = state != null && _latch.update(state, risk);
    final key = (state?.online == true, risk.title, risk.detail);
    if (_last == key && !ring) return;
    _last = key;
    unawaited(
      _send('update', {
        'online': key.$1,
        'title': risk.title,
        'detail': risk.detail,
        'ring': ring,
      }),
    );
  }

  Future<void> _send(String method, [Object? args]) async {
    final session = _session;
    try {
      await _channel.invokeMethod<void>(method, args);
    } on PlatformException {
      if (_session == session && _running) status.value = 'error';
    }
  }

  void settings() => unawaited(_send('settings'));
  void stop() {
    if (!supported) return;
    _session++;
    _channel.setMethodCallHandler(null);
    _running = false;
    status.value = 'stopped';
    _latest = null;
    _last = null;
    _budget = BudgetLatch();
    unawaited(_send('stop'));
  }
}
