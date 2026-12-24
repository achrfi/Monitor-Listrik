import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'design.dart';

class WifiForm extends StatefulWidget {
  const WifiForm({
    super.key,
    required this.api,
    required this.session,
    required this.names,
    required this.enabled,
  });

  final MonitorApi api;
  final int session;
  final List<String> names;
  final bool enabled;

  @override
  State<WifiForm> createState() => _WifiFormState();
}

class _WifiFormState extends State<WifiForm> {
  final _name = TextEditingController();
  final _password = TextEditingController();
  bool _open = false, _saving = false, _hidden = true;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _password.dispose();
    super.dispose();
  }

  void _close() {
    _password.clear();
    _name.clear();
    setState(() {
      _open = false;
      _hidden = true;
      _error = null;
    });
  }

  String? _validate(String name, String password) {
    if (name.trim().isEmpty ||
        utf8.encode(name).length > 32 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(name)) {
      return 'Isi nama Wi-Fi sepanjang 1–32 byte.';
    }
    if (widget.names.contains(name)) return 'Nama Wi-Fi sudah tersimpan.';
    if (!RegExp(r'^[\x20-\x7e]{8,63}$').hasMatch(password)) {
      return 'Gunakan 8–63 karakter ASCII untuk sandi.';
    }
    if (name == password) return 'Nama Wi-Fi dan sandi harus berbeda.';
    return null;
  }

  Future<void> _save() async {
    if (_saving || !widget.enabled) return;
    final error = _validate(_name.text, _password.text);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    setState(() {
      _saving = true;
      _hidden = true;
      _error = null;
    });
    try {
      final request = widget.api.addWifi(
        widget.session,
        _name.text,
        _password.text,
      );
      _password.clear();
      await request;
      if (mounted) _close();
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_open) {
      return FilledButton.icon(
        onPressed: widget.enabled ? () => setState(() => _open = true) : null,
        icon: const Icon(Icons.add_rounded, size: 20),
        label: const Text('Tambah jaringan'),
      );
    }
    final enabled = widget.enabled && !_saving;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Tambah jaringan', style: heading),
        const SizedBox(height: 4),
        const Text(
          'Wi-Fi aktif tetap terhubung. Setelah disimpan, pilih “Pakai” untuk mencoba jaringan baru.',
          style: caption,
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _name,
          enabled: enabled,
          autofocus: true,
          autocorrect: false,
          enableSuggestions: false,
          autofillHints: null,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(labelText: 'Nama Wi-Fi (SSID)'),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _password,
          enabled: enabled,
          obscureText: _hidden,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          autofillHints: null,
          onSubmitted: (_) => _save(),
          decoration: InputDecoration(
            labelText: 'Sandi Wi-Fi',
            suffixIcon: IconButton(
              tooltip: _hidden ? 'Tampilkan sandi' : 'Sembunyikan sandi',
              onPressed: enabled
                  ? () => setState(() => _hidden = !_hidden)
                  : null,
              icon: Icon(
                _hidden
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                size: 20,
              ),
            ),
          ),
        ),
        if (_error != null)
          Semantics(
            liveRegion: true,
            child: Text(_error!, style: caption.copyWith(color: danger)),
          ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton(
              onPressed: enabled ? _save : null,
              child: Text(_saving ? 'Mengirim…' : 'Simpan'),
            ),
            TextButton(
              onPressed: _saving ? null : _close,
              child: const Text('Batal'),
            ),
          ],
        ),
        const Divider(height: 24, color: border),
      ],
    );
  }
}
