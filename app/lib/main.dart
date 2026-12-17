import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'dashboard.dart';
import 'design.dart';
import 'history.dart';
import 'login.dart';
import 'settings.dart';

void main() => runApp(const MonitorApp());

class MonitorApp extends StatelessWidget {
  const MonitorApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Monitor Listrik',
    debugShowCheckedModeBanner: false,
    theme: monitorTheme(),
    home: const MonitorShell(),
  );
}

class MonitorShell extends StatefulWidget {
  const MonitorShell({super.key});

  @override
  State<MonitorShell> createState() => _MonitorShellState();
}

class _MonitorShellState extends State<MonitorShell> {
  final _address = TextEditingController(
    text: const String.fromEnvironment(
      'IOT_SERVER_URL',
      defaultValue: 'http://192.168.1.10:8080',
    ),
  );
  final _token = TextEditingController();
  MonitorApi? _api;
  MonitorState? _state;
  StreamSubscription<MonitorState>? _live;
  Completer<void>? _stopStream;
  Timer? _reconnect;
  String? _loginError;
  String? _connectionError;
  bool _connecting = false;
  final _sending = <String>{};
  bool _streamReady = false;
  int _page = 0;

  @override
  void dispose() {
    _closeStream();
    _api?.close();
    _address.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    if (_connecting) return;
    final origin = kIsWeb ? Uri.base : Uri.tryParse(_address.text.trim());
    if (origin == null ||
        origin.host.isEmpty ||
        !['http', 'https'].contains(origin.scheme) ||
        origin.userInfo.isNotEmpty) {
      setState(
        () => _loginError =
            'Isi alamat server yang valid, termasuk http:// dan port.',
      );
      return;
    }
    final token = _token.text.trim();
    if (token.isEmpty) {
      setState(() => _loginError = 'Isi token operator.');
      return;
    }
    setState(() {
      _connecting = true;
      _loginError = null;
    });
    final api = MonitorApi(origin, token);
    try {
      final state = await api.state();
      if (!mounted) {
        api.close();
        return;
      }
      setState(() {
        _api = api;
        _state = state;
        _connectionError = null;
        _token.clear();
      });
      _watchState(api);
    } on ApiException catch (error) {
      api.close();
      if (mounted) setState(() => _loginError = error.message);
    } finally {
      if (mounted) setState(() => _connecting = false);
    }
  }

  void _watchState(MonitorApi api) {
    final stop = Completer<void>();
    _stopStream = stop;

    bool isCurrent() =>
        mounted && identical(api, _api) && identical(stop, _stopStream);

    void reconnect([ApiException? error]) {
      if (!isCurrent()) return;
      setState(
        () => _connectionError =
            error?.message ?? 'Koneksi data langsung terputus.',
      );
      if (error?.status != 401) {
        _reconnect = Timer(const Duration(seconds: 1), () {
          if (isCurrent()) _watchState(api);
        });
      }
    }

    _live = api
        .liveState(stop.future)
        .listen(
          (state) {
            if (!isCurrent()) return;
            setState(() {
              _state = state;
              _streamReady = true;
              _connectionError = null;
            });
          },
          onError: (Object error) =>
              reconnect(error is ApiException ? error : null),
          onDone: reconnect,
          cancelOnError: true,
        );
  }

  void _closeStream() {
    _reconnect?.cancel();
    final stop = _stopStream;
    _stopStream = null;
    stop?.complete();
    unawaited(_live?.cancel());
    _live = null;
  }

  void _disconnect() {
    _closeStream();
    _api?.close();
    setState(() {
      _api = null;
      _state = null;
      _streamReady = false;
      _connectionError = null;
      _page = 0;
    });
  }

  Future<void> _command(String target, int value) async {
    final api = _api;
    if (api == null ||
        !_streamReady ||
        _sending.contains(target) ||
        _state?.ready != true ||
        _connectionError != null ||
        _state!.pending(target)) {
      return;
    }
    setState(() => _sending.add(target));
    try {
      await api.command(target, value);
    } on ApiException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    } finally {
      if (mounted) setState(() => _sending.remove(target));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    final live = _connectionError == null && _streamReady;
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final enabled = live && state?.ready == true;
    const labels = ['Ringkasan', 'Colokan', 'Riwayat', 'Pengaturan'];
    final tabs = [
      for (var i = 0; i < labels.length; i++)
        TabLink(
          labels[i],
          selected: _page == i,
          compact: !wide,
          onPressed: () => setState(() => _page = i),
        ),
    ];
    final gap = wide ? 32.0 : 16.0;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Container(
              alignment: Alignment.center,
              padding: EdgeInsets.symmetric(horizontal: gap, vertical: 8),
              decoration: const BoxDecoration(border: Border(bottom: rule)),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 960),
                child: Row(
                  children: [
                    Image.asset(
                      'assets/bolt.png',
                      width: 32,
                      height: 32,
                      excludeFromSemantics: true,
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text('Monitor Listrik', style: heading),
                    ),
                    if (state == null)
                      TextButton(
                        onPressed: () => showGuide(context),
                        child: Text(
                          MediaQuery.sizeOf(context).width < 360
                              ? '[?]'
                              : '[?] Panduan',
                          semanticsLabel: 'Panduan koneksi',
                        ),
                      )
                    else ...[
                      if (wide) ...tabs,
                      if (wide) const SizedBox(width: 12),
                      FilledButton(
                        onPressed: _sending.isNotEmpty ? null : _disconnect,
                        child: const Text('Keluar'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (!wide && state != null)
              Wrap(alignment: WrapAlignment.center, children: tabs),
            Expanded(
              child: SingleChildScrollView(
                key: ValueKey(state == null ? -1 : _page),
                padding: EdgeInsets.symmetric(
                  horizontal: gap,
                  vertical: state == null && wide ? 56 : 24,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 960),
                    child: state == null
                        ? Login(
                            token: _token,
                            address: _address,
                            connecting: _connecting,
                            error: _loginError,
                            connect: _connect,
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              ConnectionLine(state: state, live: live),
                              if (_connectionError != null)
                                Text(
                                  _connectionError!,
                                  style: const TextStyle(color: danger),
                                ),
                              const SizedBox(height: 16),
                              switch (_page) {
                                1 => Outlets(
                                  state: state,
                                  enabled: enabled,
                                  send: _command,
                                  sending: _sending,
                                ),
                                2 => HistoryPage(
                                  api: _api!,
                                  state: state,
                                  live: live,
                                ),
                                3 => SettingsForm(
                                  state: state,
                                  enabled: enabled,
                                  send: _command,
                                  sending: _sending,
                                ),
                                _ => Dashboard(state: state),
                              },
                            ],
                          ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
