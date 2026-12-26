import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'billing.dart';
import 'dashboard.dart';
import 'design.dart';
import 'hazards.dart';
import 'history.dart';
import 'login.dart';
import 'mobile_alarms.dart';
import 'settings.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    SystemUiOverlayStyle.light.copyWith(
      systemNavigationBarColor: night,
      statusBarColor: Colors.transparent,
    ),
  );
  runApp(const MonitorApp());
}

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
  final _alarms = MobileAlarms();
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
    _alarms.stop();
    _alarms.status.dispose();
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
      unawaited(_alarms.start());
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
      if (error?.status == 401) {
        _alarms.stop();
      } else {
        _alarms.update(null);
      }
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
            _alarms.update(state);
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
    _alarms.stop();
    _api?.close();
    setState(() {
      _api = null;
      _state = null;
      _streamReady = false;
      _connectionError = null;
      _page = 0;
    });
  }

  Future<void> _command(String target, int value, {int? wifiSession}) async {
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
      if (target == 'wifi' && wifiSession != null) {
        await api.switchWifi(wifiSession, value);
      } else {
        await api.command(target, value);
      }
    } on ApiException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    } finally {
      if (mounted) setState(() => _sending.remove(target));
    }
  }

  void _select(int page) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _page = page);
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    if (state == null) {
      return Scaffold(
        body: SafeArea(
          child: Login(
            token: _token,
            address: _address,
            connecting: _connecting,
            error: _loginError,
            connect: _connect,
          ),
        ),
      );
    }
    final live = _connectionError == null && _streamReady;
    final enabled = live && state.ready;
    final width = MediaQuery.sizeOf(context).width;
    final compact = width < 640;
    final alarm = state.sample?['alarm'] as int?;
    final risk = live ? Hazards.from(state) : Hazards.clear;
    final stale = state.sample != null && !(live && state.online);
    final wide =
        width >= 920 && MediaQuery.textScalerOf(context).scale(15) <= 18;
    final gap = width >= 680 ? 32.0 : 16.0;
    const labels = [
      'Ringkasan',
      'Colokan',
      'Riwayat',
      'Manajemen Listrik',
      'Pengaturan',
    ];
    const icons = [
      Icons.home_outlined,
      Icons.power_outlined,
      Icons.insert_chart_outlined,
      Icons.account_balance_wallet_outlined,
      Icons.settings_outlined,
    ];
    final navigation = Row(
      children: [
        for (var i = 0; i < labels.length; i++)
          if (wide)
            TabLink(
              labels[i],
              selected: _page == i,
              onPressed: () => _select(i),
            )
          else
            Expanded(
              child: Semantics(
                selected: _page == i,
                button: true,
                label: i == 3 ? 'Biaya' : labels[i],
                excludeSemantics: true,
                onTap: () => _select(i),
                child: InkWell(
                  onTap: () => _select(i),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(3, 11, 3, 10),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          icons[i],
                          size: 24,
                          color: _page == i ? amber : mutedInk,
                        ),
                        const SizedBox(height: 4),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            i == 3 ? 'Biaya' : labels[i],
                            style: caption.copyWith(
                              fontSize: 12,
                              color: _page == i ? amber : mutedInk,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
      ],
    );
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Scaffold(
      bottomNavigationBar: wide || keyboard
          ? null
          : Material(
              color: surface,
              child: SafeArea(
                top: false,
                child: DecoratedBox(
                  decoration: const BoxDecoration(border: Border(top: rule)),
                  child: navigation,
                ),
              ),
            ),
      body: SafeArea(
        bottom: wide,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1144),
            child: Column(
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    gap,
                    wide ? 17 : 6,
                    gap,
                    wide ? 14 : 4,
                  ),
                  child: Row(
                    children: [
                      const BrandMark(),
                      const SizedBox(width: 11),
                      if (compact)
                        Expanded(child: PageTitle(labels[_page]))
                      else
                        Expanded(
                          child: Text(
                            'Monitor Listrik',
                            style: heading.copyWith(
                              fontSize: 19,
                              letterSpacing: -.65,
                            ),
                          ),
                        ),
                      if (wide) ...[navigation, const SizedBox(width: 32)],
                      if (stale || (alarm ?? 0) > 0 || risk.active)
                        Icon(
                          stale
                              ? Icons.cloud_off_outlined
                              : Icons.warning_amber_rounded,
                          semanticLabel: stale
                              ? 'Data kedaluwarsa'
                              : risk.active
                              ? risk.title
                              : 'Alarm aktif: $alarm',
                          color:
                              stale ||
                                  (risk.hot == 0 &&
                                      risk.level < 2 &&
                                      (alarm ?? 0) <= 2)
                              ? amber
                              : danger,
                        ),
                      IconButton(
                        tooltip: 'Keluar',
                        onPressed: _sending.isEmpty ? _disconnect : null,
                        icon: const Icon(
                          Icons.logout_rounded,
                          color: mutedInk,
                          size: 22,
                        ),
                      ),
                    ],
                  ),
                ),
                if (wide) const Divider(height: 1),
                Expanded(
                  child: SingleChildScrollView(
                    key: ValueKey(_page),
                    padding: EdgeInsets.fromLTRB(gap, wide ? 24 : 6, gap, 32),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          runSpacing: 6,
                          spacing: 12,
                          children: [
                            if (!compact) PageTitle(labels[_page]),
                            ConnectionLine(state: state, live: live),
                          ],
                        ),
                        if (_connectionError != null)
                          Text(
                            _connectionError!,
                            style: caption.copyWith(color: danger),
                          ),
                        const SizedBox(height: 16),
                        AlarmLine(state: state, live: live, risk: risk),
                        if (live &&
                            state.online &&
                            state.billing?['alert'] != null)
                          BudgetNotice(
                            data: state.billing!,
                            open: _page == 3 ? null : () => _select(3),
                          ),
                        if (MobileAlarms.supported &&
                            (_page == 4 || _page == 0))
                          ValueListenableBuilder<String>(
                            valueListenable: _alarms.status,
                            builder: (context, status, _) {
                              if (status == 'starting' ||
                                  status == 'stopped' ||
                                  (_page == 0 && status == 'on')) {
                                return const SizedBox.shrink();
                              }
                              final label = switch (status) {
                                'on' =>
                                  'Alarm HP aktif · Daya ≥ ${Hazards.warningPercent}% atau suhu mencapai batas.',
                                'quiet' =>
                                  'Suara alarm HP dinonaktifkan di Android.',
                                'blocked' => 'Notifikasi bahaya diblokir. Izinkan notifikasi di Android.',
                                _ => 'Alarm HP belum aktif. Buka pengaturan dan kembali ke aplikasi.',
                              };
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 14),
                                child: Panel(
                                  padding: const EdgeInsets.all(12),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: IconLabel(
                                          icon: Icons.notifications_outlined,
                                          color: status == 'on'
                                              ? success
                                              : amber,
                                          label: label,
                                        ),
                                      ),
                                      TextButton(
                                        onPressed: _alarms.settings,
                                        child: const Text('Atur'),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        switch (_page) {
                          1 => Outlets(
                            api: _api!,
                            live: live,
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
                          3 => BillingPage(
                            api: _api!,
                            state: state,
                            live: live,
                          ),
                          4 => SettingsForm(
                            api: _api!,
                            state: state,
                            live: live,
                            enabled: enabled,
                            send: _command,
                            sending: _sending,
                          ),
                          _ => Dashboard(
                            state: state,
                            live: live,
                            select: _select,
                          ),
                        },
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
