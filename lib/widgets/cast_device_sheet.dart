import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../app_state/cast_prefs.dart';
import '../services/dlna/dlna_device.dart';
import '../services/dlna/dlna_discovery.dart';
import '../services/dlna/dlna_manual.dart';
import '../theme/app_colors.dart';
import 'cast_manual_dialog.dart';
import 'cast_sheet_chrome.dart';

/// Membuka overlay pemilihan perangkat, mengembalikan TV yang dipilih pengguna; batal mengembalikan null.
///
/// Paket self-signed iOS tidak bisa mengirim multicast SSDP, hanya menampilkan perangkat yang ditambahkan manual; platform lain default otomatis
/// pencarian, juga menyediakan fallback tambah manual (berguna saat subnet terisolasi / TV lama tidak membalas M-SEARCH).
Future<DlnaDevice?> showCastDevicePicker(
  BuildContext context, {
  Future<List<DlnaDevice>> Function()? scan,
  Future<DlnaDevice?> Function(Uri location)? fetchDevice,
  ManualDeviceProbe? manualProbe,
}) {
  return showModalBottomSheet<DlnaDevice>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (BuildContext context) => _CastDeviceSheet(
      scan: scan ?? const DlnaDiscovery().scan,
      fetchDevice: fetchDevice ?? fetchDeviceDescription,
      manualProbe: manualProbe ?? const ManualDeviceProbe(),
      canDiscover: defaultTargetPlatform != TargetPlatform.iOS,
    ),
  );
}

class _CastDeviceSheet extends StatefulWidget {
  const _CastDeviceSheet({
    required this.scan,
    required this.fetchDevice,
    required this.manualProbe,
    required this.canDiscover,
  });

  final Future<List<DlnaDevice>> Function() scan;
  final Future<DlnaDevice?> Function(Uri location) fetchDevice;
  final ManualDeviceProbe manualProbe;
  final bool canDiscover;

  @override
  State<_CastDeviceSheet> createState() => _CastDeviceSheetState();
}

class _CastDeviceSheetState extends State<_CastDeviceSheet> {
  bool _loading = true;
  List<DlnaDevice> _devices = const <DlnaDevice>[];
  String _error = '';

  /// Perangkat sudah dipilih: tidak boleh pop layer lagi saat animasi keluar sedang berlangsung.
  bool _picked = false;

  @override
  void initState() {
    super.initState();
    unawaited(_search());
  }

  Future<void> _search() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    final List<DlnaDevice> found = <DlnaDevice>[];
    String failure = '';
    if (widget.canDiscover) {
      try {
        found.addAll(await widget.scan());
      } catch (error) {
        failure = '$error';
      }
    }
    final List<SavedCastDevice> saved = savedCastDevicesNotifier.value;
    if (saved.isNotEmpty) {
      final List<DlnaDevice?> resolved = await Future.wait(
        saved.map((SavedCastDevice item) => widget.fetchDevice(item.location)),
      );
      for (final DlnaDevice? device in resolved) {
        if (device != null && !found.contains(device)) {
          found.add(device.copyWith(manual: true));
        }
      }
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _devices = found;
      _loading = false;
      _error = found.isEmpty ? failure : '';
    });
  }

  Future<void> _addManual() async {
    final DlnaDevice? added = await showDialog<DlnaDevice>(
      context: context,
      builder: (BuildContext context) =>
          ManualDeviceDialog(probe: widget.manualProbe),
    );
    if (added == null || !mounted) {
      return;
    }
    await addSavedCastDevice(added);
    if (mounted) {
      Navigator.of(context).pop(added);
    }
  }

  Future<void> _removeSaved(DlnaDevice device) async {
    await removeSavedCastDevice(device.location);
    if (!mounted) {
      return;
    }
    setState(() {
      _devices = _devices.where((DlnaDevice item) => item != device).toList();
    });
  }

  @override
  Widget build(BuildContext context) {
    final String subtitle = _loading
        ? (widget.canDiscover ? 'Mencari perangkat di Wi-Fi yang sama…' : 'Memeriksa TV tersimpan…')
        : (widget.canDiscover ? 'Pilih TV atau box untuk cast' : 'iOS hanya mendukung TV yang ditambahkan manual');
    return SafeArea(
      top: false,
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.72,
        ),
        decoration: const BoxDecoration(
          color: AppTokens.immersiveSurface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const CastSheetHandle(),
            _buildHeader(subtitle),
            _buildBody(),
            CastSheetHint(castKeepRunningHint()),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(String subtitle) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 6, 8, 8),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(
                    'Cast',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppTokens.immersiveTextTertiary,
                    ),
                  ),
                ],
              ),
            ),
            TextButton.icon(
              onPressed: _addManual,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Tambah Manual'),
              style: TextButton.styleFrom(
                foregroundColor: Colors.white.withValues(alpha: 0.86),
                textStyle: const TextStyle(fontSize: 12.5),
              ),
            ),
            IconButton(
              tooltip: 'Cari Ulang',
              onPressed: _loading ? null : _search,
              icon: Icon(
                Icons.refresh_rounded,
                size: 20,
                color: Colors.white.withValues(alpha: _loading ? 0.3 : 0.76),
              ),
            ),
          ],
        ),
      );

  Widget _buildBody() {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
        ),
      );
    }
    if (_error.isNotEmpty) {
      return _message(_error, AppTokens.immersiveAccentBright, 18);
    }
    if (_devices.isEmpty) {
      return _message(
        widget.canDiscover
            ? 'Tidak menemukan perangkat cast. Pastikan berada di Wi-Fi yang sama dengan TV dan DLNA / cast aktif, atau ketuk"Tambah Manual" di kanan atas untuk memasukkan IP TV.'
            : 'Belum ada TV tersimpan. Ketuk"Tambah Manual" di kanan atas dan masukkan IP lokal TV untuk mulai cast.',
        AppTokens.immersiveTextTertiary,
        20,
      );
    }
    return _buildList();
  }

  Widget _message(String text, Color color, double bottom) => Padding(
        padding: EdgeInsets.fromLTRB(18, 6, 18, bottom),
        child: Text(
          text,
          style: TextStyle(fontSize: 12.5, height: 1.6, color: color),
        ),
      );

  Widget _buildList() => Flexible(
        child: ListView.builder(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 8),
          itemCount: _devices.length,
          itemBuilder: (BuildContext context, int index) =>
              _buildRow(_devices[index]),
        ),
      );

  Widget _buildRow(DlnaDevice device) {
    final String detail =
        device.subtitle.isEmpty ? device.location.host : device.subtitle;
    return ListTile(
      leading: const Icon(Icons.tv_rounded, color: Colors.white),
      title: Text(
        device.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 14, color: Colors.white),
      ),
      subtitle: detail.isEmpty && !device.manual
          ? null
          : Text(
              detail,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11.5,
                color: AppTokens.immersiveTextTertiary,
              ),
            ),
      trailing: device.manual
          ? IconButton(
              tooltip: 'Hapus',
              onPressed: () => unawaited(_removeSaved(device)),
              icon: Icon(
                Icons.delete_outline_rounded,
                size: 18,
                color: Colors.white.withValues(alpha: 0.54),
              ),
            )
          : null,
      onTap: () {
        if (_picked) {
          return;
        }
        _picked = true;
        Navigator.of(context).pop(device);
      },
    );
  }
}
