import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'costs.dart';
import 'design.dart';

class BudgetNotice extends StatelessWidget {
  const BudgetNotice({super.key, required this.data, required this.open});
  final Json data;
  final VoidCallback? open;

  @override
  Widget build(BuildContext context) {
    final color = data['alert'] == 'limit' ? danger : amber;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .1),
        borderRadius: corners,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                IconLabel(
                  icon: Icons.account_balance_wallet_outlined,
                  label: budgetTitle(data),
                  color: color,
                ),
                const SizedBox(height: 4),
                Text(budgetDetail(data), style: caption),
              ],
            ),
          ),
          if (open != null)
            IconButton(
              onPressed: open,
              tooltip: 'Lihat anggaran',
              icon: const Icon(Icons.chevron_right_rounded),
            ),
        ],
      ),
    );
  }
}

class CostPreview extends StatelessWidget {
  const CostPreview({
    super.key,
    required this.state,
    required this.online,
    required this.open,
  });
  final MonitorState state;
  final bool online;
  final VoidCallback open;

  @override
  Widget build(BuildContext context) {
    final b = state.billing;
    if (b == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Panel(
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Biaya terminal', style: heading),
                  const SizedBox(height: 5),
                  if (b['effective_cents'] == null)
                    const Text(
                      'Atur tarif atau catat token untuk melihat estimasi.',
                      style: caption,
                    )
                  else
                    Text(
                      'Hari ini ${rupiah(online ? b['today'] : null)}  ·  Bulan ini ${rupiah(online ? b['month'] : null)}',
                      style: caption,
                    ),
                ],
              ),
            ),
            IconButton(
              onPressed: open,
              tooltip: 'Manajemen Listrik',
              icon: const Icon(Icons.chevron_right_rounded, color: amber),
            ),
          ],
        ),
      ),
    );
  }
}

class BillingPage extends StatelessWidget {
  const BillingPage({
    super.key,
    required this.api,
    required this.state,
    required this.live,
  });
  final MonitorApi api;
  final MonitorState state;
  final bool live;

  @override
  Widget build(BuildContext context) {
    final data = state.billing;
    if (data == null) {
      return const Panel(
        child: Text('Perbarui server Monitor Listrik untuk mengelola biaya.'),
      );
    }
    final prepaid = data['mode'] == 'prepaid';
    final online = live && state.online;
    final valid =
        online && state.sample?['e'] != null && state.sample?['alarm'] != 1;
    final canBuy = valid && state.ready;
    final rate = data['effective_cents'] as int?;
    final budget = data['budget'] as int?;
    final month = online ? data['month'] as int? : null;
    final ratio = budget != null && month != null ? month / budget : null;
    final token = data['purchase'] as Json?;
    final percent = online ? data['percent'] as num? : null;
    final forecast = online ? data['forecast_wh'] as int? : null;
    void edit({bool topup = false}) {
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _BillingDialog(api: api, data: data, topup: topup),
      );
    }

    final summary = Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              IconLabel(
                icon: Icons.account_balance_wallet_outlined,
                label: prepaid ? 'Prabayar' : 'Pascabayar',
              ),
              TextButton(
                onPressed: live ? () => edit() : null,
                child: const Text('Atur biaya'),
              ),
            ],
          ),
          const Text('Biaya terminal bulan ini · WIB', style: caption),
          const SizedBox(height: 4),
          Text(
            rupiah(month),
            style: numberStyle.copyWith(fontSize: 32, color: amber),
          ),
          const SizedBox(height: 16),
          if (rate == null)
            Text(
              prepaid
                  ? 'Catat isi ulang pertama untuk menghitung biaya per kWh.'
                  : 'Pilih Atur biaya untuk mengisi tarif atau beralih ke Prabayar.',
              style: bodyStyle,
            )
          else ...[
            _Line('Hari ini', rupiah(online ? data['today'] : null)),
            _Line(
              prepaid ? 'Tarif isi ulang terakhir' : 'Tarif listrik',
              tariff(rate),
            ),
            if (!valid)
              const Text(
                'Menunggu energi PZEM yang valid dan terkini.',
                style: caption,
              ),
          ],
          const Divider(height: 30),
          _Line(
            'Anggaran bulanan',
            budget == null ? 'Belum diatur' : rupiah(budget),
          ),
          if (ratio != null) ...[
            _Bar(
              ratio,
              color: ratio >= 1
                  ? danger
                  : ratio >= .75
                  ? amber
                  : success,
            ),
            Text(
              '${billingNumber(ratio * 100, 1)}% terpakai · ${month! > budget! ? 'Lebih' : 'Sisa'} ${rupiah((budget - month).abs())}',
              style: caption,
            ),
          ],
        ],
      ),
    );
    final prediction = Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            prepaid
                ? 'Prediksi kebutuhan token'
                : 'Estimasi tagihan akhir bulan',
            style: heading,
          ),
          const SizedBox(height: 14),
          Text(rupiah(online ? data['forecast'] : null), style: numberStyle),
          _Line('Energi sebulan', energyText(forecast)),
          if (forecast != null && budget != null && data['forecast'] != null)
            _Line(
              data['forecast'] > budget
                  ? 'Perkiraan kelebihan'
                  : 'Perkiraan sisa anggaran',
              rupiah((budget - (data['forecast'] as int)).abs()),
            ),
          const SizedBox(height: 8),
          Text(
            forecast == null
                ? 'Perlu data harian dan bulanan yang valid setelah tiga hari pertama bulan ini.'
                : 'Berdasarkan rata-rata hingga kemarin. Hanya pemakaian terminal, di luar biaya tetap dan pajak tambahan.',
            style: caption,
          ),
        ],
      ),
    );
    final refill = Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Sejak isi ulang terakhir', style: heading),
          const SizedBox(height: 12),
          if (token == null)
            const Text('Belum ada isi ulang tercatat.', style: caption)
          else ...[
            Text(rupiah(online ? data['used_cost'] : null), style: numberStyle),
            _Line(
              'Pemakaian terminal',
              energyText(online ? data['used_wh'] : null),
            ),
            _Line('Energi dibeli', energyText(token['wh'])),
            if (percent != null) ...[
              _Bar(percent / 100, color: cool),
              Text(
                '${billingNumber(percent, 1)}% dari kWh yang dibeli',
                style: bodyStyle,
              ),
            ],
            if (data['reset'] == true)
              Text(
                'Penghitung PZEM turun. Perbandingan tersedia lagi setelah isi ulang berikutnya.',
                style: caption.copyWith(color: danger),
              ),
          ],
          const SizedBox(height: 10),
          const Text(
            'Hanya empat colokan terminal. Saldo meter PLN rumah tidak terbaca.',
            style: caption,
          ),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: canBuy ? () => edit(topup: true) : null,
            child: const Text('Catat isi ulang'),
          ),
          if (!canBuy)
            const Text(
              'Tunggu ESP32 siap dan energi PZEM terbaca.',
              style: caption,
            ),
        ],
      ),
    );
    final history = <Widget>[
      const SectionTitle(
        'Riwayat pembelian token',
        icon: Icons.receipt_long_outlined,
      ),
      _Purchases(key: ValueKey(data['last_purchase_id']), api: api),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth >= 700) {
          return CardGrid(
            children: [
              Column(
                children: [
                  summary,
                  if (prepaid) ...[const SizedBox(height: 16), prediction],
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  prepaid ? refill : prediction,
                  if (prepaid || data['last_purchase_id'] != null) ...history,
                ],
              ),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            summary,
            if (prepaid) ...[const SizedBox(height: 16), refill],
            const SizedBox(height: 16),
            prediction,
            if (prepaid || data['last_purchase_id'] != null) ...history,
          ],
        );
      },
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar(this.ratio, {required this.color});
  final double ratio;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: LinearProgressIndicator(
      value: ratio.clamp(0, 1),
      color: color,
      backgroundColor: raised,
      borderRadius: BorderRadius.circular(5),
      minHeight: 6,
    ),
  );
}

class _Line extends StatelessWidget {
  const _Line(this.label, this.value);
  final String label, value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 10,
      children: [
        Text(label, style: caption),
        Text(value, style: bodyStyle.copyWith(fontWeight: FontWeight.w700)),
      ],
    ),
  );
}

class _Purchases extends StatefulWidget {
  const _Purchases({super.key, required this.api});
  final MonitorApi api;
  @override
  State<_Purchases> createState() => _PurchasesState();
}

class _PurchasesState extends State<_Purchases> {
  late Future<List<Json>> _rows = widget.api.purchases();
  int _limit = 5;

  @override
  Widget build(BuildContext context) => Panel(
    child: FutureBuilder<List<Json>>(
      future: _rows,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return TextButton(
            onPressed: () => setState(() => _rows = widget.api.purchases()),
            child: const Text('Riwayat gagal dimuat. Coba lagi'),
          );
        }
        final rows = snapshot.data;
        if (rows == null) return const Text('Memuat riwayat…', style: caption);
        if (rows.isEmpty) {
          return const Text('Belum ada pembelian token.', style: caption);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final row in rows.take(_limit)) ...[
              if (row != rows.first) const Divider(height: 24),
              _Line(rupiah(row['amount']), energyText(row['wh'])),
              Text(
                '${(row['recorded'] as String).substring(0, 16).replaceFirst('T', ' ')} WIB  ·  ${tariff((row['amount'] * 100000 / row['wh']).round())}',
                style: caption,
              ),
            ],
            if (rows.length > _limit)
              TextButton(
                onPressed: () => setState(() => _limit += 5),
                child: const Text('Lihat lebih banyak'),
              ),
          ],
        );
      },
    ),
  );
}

class _BillingDialog extends StatefulWidget {
  const _BillingDialog({
    required this.api,
    required this.data,
    required this.topup,
  });
  final MonitorApi api;
  final Json data;
  final bool topup;
  @override
  State<_BillingDialog> createState() => _BillingDialogState();
}

class _BillingDialogState extends State<_BillingDialog> {
  late bool _prepaid = widget.data['mode'] == 'prepaid';
  final _first = TextEditingController(), _second = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (!widget.topup) {
      final cents = widget.data['rate_cents'] as int?;
      if (cents != null) _first.text = billingNumber(cents / 100, 2);
      _second.text = widget.data['budget']?.toString() ?? '';
    }
  }

  @override
  void dispose() {
    _first.dispose();
    _second.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final body = <String, dynamic>{'revision': widget.data['revision']};
    if (widget.topup) {
      final amount = scaledInput(_first.text, 0);
      final wh = scaledInput(_second.text, 3);
      if (amount == null ||
          amount < 1 ||
          amount > 100000000 ||
          wh == null ||
          wh < 1 ||
          wh > 100000000) {
        setState(
          () => _error = 'Isi nominal Rp1–100.000.000 dan energi 0,001–100.000 kWh. Tanpa pemisah ribuan.',
        );
        return;
      }
      body.addAll({'amount': amount, 'wh': wh});
    } else {
      final rate = _prepaid
          ? widget.data['rate_cents'] as int?
          : scaledInput(_first.text, 2);
      final budget = scaledInput(_second.text, 0);
      if (!_prepaid && (rate == null || rate < 1 || rate > 10000000)) {
        setState(
          () => _error = 'Isi tarif sampai Rp100.000 dengan maksimal 2 desimal, misalnya 1444,70.',
        );
        return;
      }
      if (_second.text.trim().isNotEmpty &&
          (budget == null || budget < 1 || budget > 1000000000)) {
        setState(
          () => _error = 'Isi anggaran Rp1–1.000.000.000 tanpa pemisah ribuan, atau kosongkan.',
        );
        return;
      }
      body.addAll({
        'mode': _prepaid ? 'prepaid' : 'postpaid',
        'budget': budget,
        'rate_cents': rate,
      });
    }
    setState(() => _busy = true);
    try {
      if (widget.topup) {
        await widget.api.recordPurchase(body);
      } else {
        await widget.api.saveBilling(body);
      }
      if (mounted) Navigator.pop(context);
    } on ApiException catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = error.message;
        });
      }
    }
  }

  Widget _field(
    TextEditingController controller,
    String label,
    String hint, {
    bool decimal = false,
  }) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: TextField(
      controller: controller,
      enabled: !_busy,
      keyboardType: TextInputType.numberWithOptions(decimal: decimal),
      decoration: InputDecoration(labelText: label, hintText: hint),
    ),
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 24),
    scrollable: true,
    title: Text(
      widget.topup ? 'Catat isi ulang' : 'Atur biaya',
      style: heading,
    ),
    content: SizedBox(
      width: 400,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.topup) ...[
            const Text(
              'Catat setelah mengisi meter. Perhitungan dimulai dari angka PZEM saat disimpan. Jangan masukkan kode token PLN.',
              style: caption,
            ),
            _field(_first, 'Nominal dibayar (Rp)', '100000'),
            _field(_second, 'Energi diterima (kWh)', '65,5', decimal: true),
          ] else ...[
            Wrap(
              spacing: 4,
              children: [
                for (final prepaid in [false, true])
                  TabLink(
                    prepaid ? 'Prabayar' : 'Pascabayar',
                    selected: _prepaid == prepaid,
                    onPressed: () {
                      if (!_busy) {
                        setState(() {
                          _prepaid = prepaid;
                          _error = null;
                        });
                      }
                    },
                  ),
              ],
            ),
            if (!_prepaid)
              _field(_first, 'Tarif (Rp/kWh)', '1444,70', decimal: true)
            else ...[
              const SizedBox(height: 12),
              const Text(
                'Tarif dihitung dari nominal dibagi kWh isi ulang terakhir. Riwayat tetap tersimpan saat berganti mode.',
                style: caption,
              ),
            ],
            _field(_second, 'Anggaran per bulan (Rp)', 'Opsional'),
            const SizedBox(height: 10),
            const Text(
              'Peringatan saat prediksi melewati anggaran atau pemakaian mencapai 90% dan 100%. Kosongkan untuk menonaktifkan.',
              style: caption,
            ),
          ],
          const SizedBox(height: 10),
          const Text('Masukkan angka tanpa pemisah ribuan.', style: caption),
          if (_error != null)
            Text(_error!, style: caption.copyWith(color: danger)),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context),
        child: const Text('Batal'),
      ),
      FilledButton(
        onPressed: _busy ? null : _save,
        child: Text(_busy ? 'Menyimpan…' : 'Simpan'),
      ),
    ],
  );
}
