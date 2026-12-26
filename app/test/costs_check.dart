import 'package:monitor_listrik/api.dart';
import 'package:monitor_listrik/costs.dart';

void main() {
  void check(bool valid) {
    if (!valid) throw StateError('Pemeriksaan biaya gagal');
  }

  check(rupiah(null) == '—');
  check(rupiah(0) == 'Rp0');
  check(rupiah(1000000) == 'Rp1.000.000');
  check(energyText(null) == '—');
  check(energyText(0) == '0 kWh');
  check(energyText(1) == '0,001 kWh');
  check(energyText(1300000) == '1300 kWh');
  check(energyText(65500) == '65,5 kWh');
  check(energyText(65050) == '65,05 kWh');
  check(energyText(12345) == '12,345 kWh');
  check(tariff(130000) == 'Rp1.300/kWh');
  check(tariff(144470) == 'Rp1.444,7/kWh');
  check(tariff(144405) == 'Rp1.444,05/kWh');
  check(billingNumber(100, 1) == '100');
  check(billingNumber(23.1, 1) == '23,1');
  check(scaledInput(billingNumber(1300, 2), 2) == 130000);
  check(scaledInput('1444,70', 2) == 144470);
  check(scaledInput('65.05', 3) == 65050);
  check(scaledInput('100.000', 0) == null);
  check(scaledInput('1e4', 0) == null);
  check(scaledInput('1,2,3', 3) == null);
  final latch = BudgetLatch();
  Json frame(String? level, [int month = 1]) => {
    'period': '2026-$month',
    'budget': 100000,
    'alert': level,
  };
  check(latch.update(frame('forecast')));
  check(!latch.update(frame('forecast')));
  check(latch.update(frame('near')));
  check(!latch.update(null));
  check(!latch.update(frame('near')));
  check(latch.update(frame('limit')));
  check(!latch.update(frame(null)));
  check(latch.update(frame('near', 2)));
}
