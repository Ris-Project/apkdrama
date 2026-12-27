import 'package:flutter/material.dart';

import '../app_state/update_channel_prefs.dart';
import '../theme/app_colors.dart';

/// Breakpoint jendela lebar panduan kanal: kaliber sama dengan breakpoint layout lebar AppShell (720).
const double updateChannelGuideWideBreakpoint = 720;

const Map<UpdateChannel, String> _channelDescriptions =
    <UpdateChannel, String>{
      UpdateChannel.prerelease: 'Pembaruan cepat, lebih dulu mencoba fitur baru; kadang bisa kurang stabil',
      UpdateChannel.stable: 'Hanya menerima versi stabil resmi, lebih stabil, ritme pembaruan lebih lambat',
    };

/// Memunculkan panduan kanal. Mengembalikan kanal yang dikonfirmasi pengguna; "Nanti saja" maupun menutup dengan mengetuk luar mengembalikan null.
///
/// Jendela lebar (desktop) memakai dialog di tengah, jendela sempit memakai overlay bawah; aksi penyimpanan diserahkan ke pemanggil.
Future<UpdateChannel?> showUpdateChannelGuide(BuildContext context) async {
  final bool wide =
      MediaQuery.sizeOf(context).width >= updateChannelGuideWideBreakpoint;
  if (wide) {
    return showDialog<UpdateChannel>(
      context: context,
      builder: (BuildContext dialogContext) => Dialog(
        // margin atas dan bipersempit: TV 1080p hanya memiliki tinggi 540 dalam pikelogis, margin default + tinggi konten
        // akan membuat 'nanti dulu' di bagian banya overflow; bungkus lagi dengan scroll untuk window lebih rendah.
        insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 12),
        backgroundColor: dialogContext.colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620, maxHeight: 500),
          child: const Padding(
            padding: EdgeInsets.fromLTRB(40, 28, 40, 24),
            child: UpdateChannelGuide(wide: true),
          ),
        ),
      ),
    );
  }
  return showModalBottomSheet<UpdateChannel>(
    context: context,
    backgroundColor: context.colors.surface,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (BuildContext sheetContext) => const SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 6, 20, 24),
          child: UpdateChannelGuide(),
        ),
      ),
    ),
  );
}

/// Isi panduan kanal: penjelasan perubahan versi baru + pilih salah satu kanal.
///
/// [onConfirm] / [onPostpone] untuk test meng-inject penangkap hasil; saat kosong lewat Navigator
/// Mengembalikan hasil (konfirmasi mengembalikan kanal yang dipilih, menunda mengembalikan null).
class UpdateChannelGuide extends StatefulWidget {
  const UpdateChannelGuide({
    super.key,
    this.wide = false,
    this.onConfirm,
    this.onPostpone,
  });

  /// Bentuk lebar hanya memperbesar ukuran judul; struktur layout sama dengan bentuk sempit.
  final bool wide;
  final ValueChanged<UpdateChannel>? onConfirm;
  final VoidCallback? onPostpone;

  @override
  State<UpdateChannelGuide> createState() => _UpdateChannelGuideState();
}

class _UpdateChannelGuideState extends State<UpdateChannelGuide> {
  UpdateChannel _selected = UpdateChannel.prerelease;

  void _confirm() {
    if (widget.onConfirm != null) {
      widget.onConfirm!(_selected);
    } else {
      Navigator.of(context).pop<UpdateChannel>(_selected);
    }
  }

  void _postpone() {
    if (widget.onPostpone != null) {
      widget.onPostpone!();
    } else {
      Navigator.of(context).pop<UpdateChannel>();
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final TextTheme textTheme = Theme.of(context).textTheme;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: const Duration(milliseconds: 350),
      builder: (BuildContext context, double t, Widget? child) =>
          Opacity(opacity: t, child: child),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(width: 18, height: 2, color: colors.brand),
              const SizedBox(width: 10),
              Text(
                'PERUBAHAN VERSI',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 2.4,
                  color: colors.accentText,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: Divider(height: 1, color: colors.hairline)),
            ],
          ),
          const SizedBox(height: 16),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text.rich(
            TextSpan(
              children: <InlineSpan>[
                const TextSpan(text: 'pembaruan,'),
                TextSpan(
                  text: 'Selangkah lebih cepat',
                  style: TextStyle(color: colors.brandBright),
                ),
              ],
            ),
            style: TextStyle(
              fontSize: widget.wide ? 28 : 24,
              fontWeight: FontWeight.w700,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          Text.rich(
            TextSpan(
              children: <InlineSpan>[
                const TextSpan(text: 'Mulai versi ini, bawaannya mengikuti '),
                TextSpan(
                  text: 'Saluran Pra-rilis',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: colors.textPrimary,
                  ),
                ),
                const TextSpan(
                  text: ': fitur baru & perbaikan langsung sampai kepadamu lebih awal dari versi stabil.'
                      'Kalau lebih suka tenang, pilih"Stabil".',
                ),
              ],
            ),
            style: TextStyle(
              fontSize: 13.5,
              height: 1.75,
              color: colors.textSecondary,
            ),
          ),
          const SizedBox(height: 20),
          for (final UpdateChannel channel in <UpdateChannel>[
            UpdateChannel.prerelease,
            UpdateChannel.stable,
          ]) ...<Widget>[
            _channelCard(colors, textTheme, channel),
            const SizedBox(height: 10),
          ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          _confirmButton(colors),
          TextButton(
            key: const ValueKey<String>('channel-guide-postpone'),
            onPressed: _postpone,
            style: TextButton.styleFrom(
              foregroundColor: colors.textTertiary,
              textStyle: const TextStyle(fontSize: 13.5),
            ),
            child: const Text('Nanti dulu, jelajahi dulu'),
          ),
          const SizedBox(height: 6),
          Text(
            'Kapan pun bisa diganti di Pengaturan → Saluran Pembaruan',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11.5, color: colors.textTertiary),
          ),
        ],
      ),
    );
  }

  Widget _channelCard(
    AppColors colors,
    TextTheme textTheme,
    UpdateChannel channel,
  ) {
    final bool selected = channel == _selected;
    final bool isPrerelease = channel == UpdateChannel.prerelease;
    return Semantics(
      button: true,
      selected: selected,
      label: channel.label,
      child: InkWell(
        key: ValueKey<String>('channel-card-${channel.storageValue}'),
        borderRadius: BorderRadius.circular(14),
        onTap: () => setState(() => _selected = channel),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 14),
          decoration: BoxDecoration(
            color: selected ? colors.accentSoft : colors.surfaceMuted,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? colors.brand : Colors.transparent,
            ),
          ),
          child: Row(
            children: <Widget>[
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  color: selected ? null : colors.accentSoft,
                  gradient: selected ? colors.brandGradient : null,
                ),
                child: Icon(
                  isPrerelease ? Icons.bolt : Icons.shield_outlined,
                  size: 19,
                  color: selected ? colors.onBrand : colors.accentText,
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Text(
                          channel.label,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: colors.textPrimary,
                          ),
                        ),
                        if (isPrerelease && !selected) ...<Widget>[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: colors.accentSoftBorder,
                              ),
                            ),
                            child: Text(
                              'Bawaan',
                              style: TextStyle(
                                fontSize: 10,
                                color: colors.accentText,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _channelDescriptions[channel] ?? channel.description,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.5,
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? colors.brand : colors.textTertiary,
                    width: 1.5,
                  ),
                ),
                child: selected
                    ? Center(
                        child: Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: colors.brand,
                          ),
                        ),
                      )
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _confirmButton(AppColors colors) {
    final String label = _selected == UpdateChannel.prerelease
        ? 'Tetap di Saluran Pra-rilis'
        : 'Ganti ke Saluran Stabil';
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: colors.brandGradient,
        borderRadius: BorderRadius.circular(14),
        boxShadow: <BoxShadow>[
          BoxShadow(color: colors.glowPrimary, blurRadius: 22),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: const ValueKey<String>('channel-guide-confirm'),
          borderRadius: BorderRadius.circular(14),
          onTap: _confirm,
          child: SizedBox(
            height: 50,
            child: Center(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w600,
                  color: colors.onBrand,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
