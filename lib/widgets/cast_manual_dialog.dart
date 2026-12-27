import 'dart:async';

import 'package:flutter/material.dart';

import '../services/dlna/dlna_device.dart';
import '../services/dlna/dlna_manual.dart';
import 'tv_text_field.dart';

/// Dialog menambah TV manual: isi IP (atau alamat dokumen deskripsi lengkap) lalu probe.
class ManualDeviceDialog extends StatefulWidget {
  const ManualDeviceDialog({super.key, required this.probe});

  final ManualDeviceProbe probe;

  @override
  State<ManualDeviceDialog> createState() => ManualDeviceDialogState();
}

class ManualDeviceDialogState extends State<ManualDeviceDialog> {
  final TextEditingController _input = TextEditingController();
  bool _probing = false;
  String _error = '';

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final String text = _input.text.trim();
    if (text.isEmpty || _probing) {
      return;
    }
    setState(() {
      _probing = true;
      _error = '';
    });
    final DlnaDevice? found = await widget.probe.probe(text);
    if (!mounted) {
      return;
    }
    if (found != null) {
      Navigator.of(context).pop(found);
      return;
    }
    setState(() {
      _probing = false;
      _error = 'Tidak menemukan perangkat cast di alamat ini. Periksa IP dan port(atau tempel alamat dokumen deskripsi lengkap).';
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Tambah TV Manual'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Di bawah remote TV, TvTextField memaksa pengaktifan keyboard, atau IP tidak dapat dimasukkan ke dalam kotak.
          TvTextField(
            controller: _input,
            enabled: !_probing,
            autofocus: true,
            decoration: const InputDecoration(
              hintText: 'Mis. 192.168.1.5 atau URL deskripsi lengkap',
              isDense: true,
            ),
            onSubmitted: (_) => unawaited(_submit()),
          ),
          if (_error.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Text(
              _error,
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ],
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _probing ? null : () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: _probing ? null : () => unawaited(_submit()),
          child: Text(_probing ? 'Menyambung…' : 'Tambah'),
        ),
      ],
    );
  }
}
