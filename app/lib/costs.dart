import 'api.dart';

String rupiah(int? value) {
  if (value == null) return '—';
  final grouped = value.toString().replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+$)'),
    (m) => '${m[1]}.',
  );
  return 'Rp$grouped';
}

String _trimDecimals(String text) =>
    text.contains(',') ? text.replaceFirst(RegExp(r',?0+$'), '') : text;

String billingNumber(num value, int digits) =>
    _trimDecimals(readNumber(value, digits));

String tariff(int? cents) {
  if (cents == null) return '—';
  final fraction = (cents % 100).toString().padLeft(2, '0');
  final price = _trimDecimals('${rupiah(cents ~/ 100)},$fraction');
  return '$price/kWh';
}

String energyText(int? wh) =>
    wh == null ? '—' : '${billingNumber(wh / 1000, 3)} kWh';

// Accept decimal comma or point but never silently truncate fractional rupiah.
int? scaledInput(String text, int decimals) {
  final value = text.trim().replaceAll(',', '.');
  if (!RegExp(r'^\d{1,10}(\.\d+)?$').hasMatch(value)) return null;
  final parts = value.split('.');
  final tail = parts.length == 2 ? parts.last : '';
  if (tail.length > decimals) return null;
  return int.tryParse('${parts.first}${tail.padRight(decimals, '0')}');
}

String budgetTitle(Json b) => switch (b['alert']) {
  'forecast' => 'Prediksi melebihi anggaran',
  'near' => 'Anggaran hampir habis',
  'limit' => 'Batas anggaran tercapai',
  _ => '',
};

String budgetDetail(Json b) {
  final forecast = b['alert'] == 'forecast';
  final amount = rupiah(b[forecast ? 'forecast' : 'month']);
  final label = forecast ? 'Prediksi akhir bulan' : 'Biaya terminal bulan ini';
  return '$label $amount dari anggaran ${rupiah(b['budget'])}. Periksa beban yang tidak digunakan.';
}

// Keep a dismissal across telemetry frames and brief reconnects. Reset on
// a new month or a new budget; a higher level can still notify immediately.
class BudgetLatch {
  (String?, int?)? _period;
  final _sent = <String>{};
  String? _active;

  bool update(Json? data) {
    if (data?['period'] != null) {
      final period = (data!['period'] as String?, data['budget'] as int?);
      if (period != _period) {
        _period = period;
        _sent.clear();
      }
    }
    final alert = data?['alert'] as String?;
    _active = alert;
    return alert != null && _sent.add(alert);
  }

  String? get active => _active;
}
