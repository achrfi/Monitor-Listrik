import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

typedef Json = Map<String, dynamic>;

class ApiException implements Exception {
  const ApiException(this.message, [this.status]);

  final String message;
  final int? status;

  @override
  String toString() => message;
}

class MonitorApi {
  MonitorApi(this.origin, this.token);

  final Uri origin;
  final String token;
  final http.Client _client = http.Client();

  Future<Json> _send(String method, String path, [Json? body]) async {
    try {
      final request = http.Request(method, origin.resolve(path))
        ..followRedirects = false
        ..headers['Authorization'] = 'Bearer $token'
        ..headers['Accept'] = 'application/json';
      if (body != null) {
        request.headers['Content-Type'] = 'application/json';
        request.body = jsonEncode(body);
      }
      final response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 4));
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Json) throw const FormatException('Expected an object');
      if (response.statusCode >= 400) {
        throw ApiException(
          decoded['error'] as String? ?? 'Server menolak permintaan.',
          response.statusCode,
        );
      }
      return decoded;
    } on TimeoutException {
      throw const ApiException('Server tidak merespons.');
    } on http.ClientException {
      throw const ApiException('Tidak bisa terhubung ke server.');
    } on FormatException {
      throw const ApiException(
        'Alamat ini tidak mengembalikan data Monitor Listrik.',
      );
    }
  }

  Future<MonitorState> state() async =>
      MonitorState(await _send('GET', '/api/state'));

  Stream<MonitorState> liveState(Future<void> stop) async* {
    final client = http.Client();
    try {
      final request =
          http.AbortableRequest(
              'GET',
              origin.resolve('/api/state/stream'),
              abortTrigger: stop,
            )
            ..headers['Authorization'] = 'Bearer $token'
            ..headers['Accept'] = 'text/event-stream';
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 401) {
        throw const ApiException(
          'Token akses berubah. Sambungkan kembali.',
          401,
        );
      }
      if (response.statusCode != 200) {
        throw const ApiException('Server belum bisa mengirim data langsung.');
      }
      final lines = response.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .timeout(const Duration(seconds: 9));
      await for (final line in lines) {
        if (!line.startsWith('data: ')) continue;
        final decoded = jsonDecode(line.substring(6));
        if (decoded is! Json) throw const FormatException('Expected an object');
        yield MonitorState(decoded);
      }
    } on TimeoutException {
      throw const ApiException('Koneksi data langsung tidak merespons.');
    } on http.RequestAbortedException {
      return; // Operator closed the live session.
    } on http.ClientException {
      throw const ApiException('Koneksi data langsung terputus.');
    } on FormatException {
      throw const ApiException('Format data langsung tidak valid.');
    } finally {
      client.close();
    }
  }

  Future<void> command(String target, int value) =>
      _send('POST', '/api/commands', {'target': target, 'value': value});

  Future<void> switchWifi(int session, int slot) =>
      _send('POST', '/api/wifi', {'session': session, 'slot': slot});

  bool get canSendPassword =>
      origin.scheme == 'https' ||
      (origin.scheme == 'http' &&
          const {'localhost', '127.0.0.1'}.contains(origin.host));

  Future<void> addWifi(int session, String name, String password) {
    if (!canSendPassword) {
      throw const ApiException('Buka dashboard lewat HTTPS atau localhost.');
    }
    return _send('POST', '/api/wifi/networks', {
      'session': session,
      'ssid': name,
      'password': password,
    });
  }

  Future<Json> history(int hours) => _send('GET', '/api/history?hours=$hours');

  Future<void> saveBilling(Json body) => _send('POST', '/api/billing', body);

  Future<void> recordPurchase(Json body) =>
      _send('POST', '/api/billing/purchases', body);

  Future<List<Json>> purchases() async {
    final data = await _send('GET', '/api/billing/purchases');
    return (data['purchases'] as List).cast<Json>();
  }

  void close() => _client.close();
}

class MonitorState {
  const MonitorState(this.json);

  final Json json;

  bool get broker => json['broker'] == true;
  bool get online =>
      broker && json['status'] == 'online' && json['fresh'] == true;
  bool get ready => online && json['ready'] == true;
  Json? get sample => json['telemetri'] as Json?;
  Json? get event => json['event'] as Json?;
  Json? get config => json['konfig'] as Json?;
  Json? get billing => json['billing'] as Json?;
  DateTime? get receivedAt => DateTime.tryParse(sample?['at'] as String? ?? '');
  Json? command(String target) => json['commands'][target] as Json?;
  bool pending(String target) => command(target)?['status'] == 'pending';
  int? reported(String target) {
    final parts = target.split('/');
    final value = config?[parts.first];
    if (value is List) return value[int.parse(parts.last) - 1] as int;
    return value as int?;
  }
}

typedef SendCommand = Future<void> Function(
  String target,
  int value, {
  int? wifiSession,
});

String switchText(int? value) => switch (value) {
  1 => 'ON',
  0 => 'OFF',
  _ => '—',
};

String eventName(String code) => switch (code) {
  'overload' => 'Beban berlebih',
  'overheat' => 'Suhu tinggi',
  'sensor_error' => 'Sensor suhu bermasalah',
  'pzem_error' => 'PZEM tidak terbaca',
  _ => 'Kejadian perangkat',
};

String localStamp(DateTime? date) {
  if (date == null) return 'Belum ada data';
  final local = date.toLocal();
  String pad(int value) => value.toString().padLeft(2, '0');
  return '${pad(local.day)}/${pad(local.month)} '
      '${pad(local.hour)}:${pad(local.minute)}:${pad(local.second)}';
}

String readNumber(Object? value, int digits) =>
    value is num ? value.toStringAsFixed(digits).replaceAll('.', ',') : '—';
