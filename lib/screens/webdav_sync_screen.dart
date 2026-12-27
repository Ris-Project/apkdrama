import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_state/tv_prefs.dart';
import '../providers/sync_providers.dart';
import '../services/device_profile.dart';
import '../services/webdav_client.dart';
import '../services/webdav_sync_settings.dart';
import '../services/webdav_transport.dart';
import '../theme/app_colors.dart';
import '../widgets/ambient_glow.dart';
import '../widgets/app_pill_button.dart';
import '../widgets/page_header.dart';
import '../widgets/page_layout.dart';

/// Membuka halaman manajemen sinkronisasi cloud WebDAV (dipakai bersama ikon setelan pojok kanan atas halaman setelan dan halaman ikuti drama).
Future<void> openWebDavSync(BuildContext context) {
  if (!WebDavSyncController.isSupported) {
    return Future<void>.value();
  }
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (BuildContext _) => const WebDavSyncScreen(),
    ),
  );
}

class WebDavSyncScreen extends ConsumerStatefulWidget {
  const WebDavSyncScreen({super.key});

  @override
  ConsumerState<WebDavSyncScreen> createState() => _WebDavSyncScreenState();
}

class _WebDavSyncScreenState extends ConsumerState<WebDavSyncScreen>
    with WidgetsBindingObserver {
  final TextEditingController _serverController = TextEditingController();
  final TextEditingController _usernameController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _dirController = TextEditingController();

  // Di mode remote TV, input box harus memaksa system keyboard muncul melalui perubahan fokus (lihat _onFieldFocusChange).
  final FocusNode _serverFocus = FocusNode(debugLabel: 'webdav.server');
  final FocusNode _usernameFocus = FocusNode(debugLabel: 'webdav.username');
  final FocusNode _passwordFocus = FocusNode(debugLabel: 'webdav.password');
  final FocusNode _dirFocus = FocusNode(debugLabel: 'webdav.dir');

  bool _obscurePassword = true;
  bool _testing = false;
  bool _initialized = false;

  /// Apakah sistem input saat ini terbuka: saat terbuka, tombol enter dikendalikan oleh input, perubahan fokus tidak memicu ulang.
  bool _imeVisible = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    for (final FocusNode node in <FocusNode>[
      _serverFocus,
      _usernameFocus,
      _passwordFocus,
      _dirFocus,
    ]) {
      node.addListener(() => _onFieldFocusChange(node));
    }
    _loadSettings();
  }

  /// Dalam mode remote, setiap kali input box mendapat fokus, paksa panggil sistem keyboard (issue #166):
  /// Saat fokus cahaya di TV tidak memunculkan keyboard, pemanggilan implisit Flutter juga sering tidak munculkan, harus melalui native
  /// SHOW_FORADA (sama dengan halaman pencarian, lihat penjelasan di device_profile).
  /// Server dan folder remote memiliki nilai default, akun / password wajib diisi jika kosong,
  /// Jika keyboard tidak bisa dipanggil, pengguna akan terjebak di dua opsi ini.
  void _onFieldFocusChange(FocusNode node) {
    if (!tvControlModeNotifier.value || !node.hasFocus || _imeVisible) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && node.hasFocus) {
        unawaited(showTvSystemKeyboard());
      }
    });
  }

  /// Kotak input sudah fokus, tekan tombol 'OK' remote lagi: fokus tidak berubah, Tap tidak akan
  /// Teruskan kunci event ke luar untuk ditangkap. Izinkan jika keyboard sudah terbuka,
  /// Dibiarkan pada jendela input method untuk menangani tombol.
  KeyEventResult _handleTvConfirmKey(FocusNode node, KeyEvent event) {
    if (!tvControlModeNotifier.value || _imeVisible) {
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final LogicalKeyboardKey key = event.logicalKey;
    if (key != LogicalKeyboardKey.select &&
        key != LogicalKeyboardKey.enter &&
        key != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    unawaited(showTvSystemKeyboard());
    return KeyEventResult.handled;
  }

  void _onFieldTap() {
    if (tvControlModeNotifier.value) {
      unawaited(showTvSystemKeyboard());
    }
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    final double keyboard = MediaQueryData.fromView(
      WidgetsBinding.instance.platformDispatcher.views.first,
    ).viewInsets.bottom / MediaQuery.of(context).devicePixelRatio;
    _imeVisible = keyboard > 0;
  }

  Future<void> _loadSettings() async {
    final WebDavSyncState syncState = await ref.read(
      webDavSyncProvider.future,
    );
    if (!mounted) {
      return;
    }
    final WebDavConfig config = syncState.settings.config;
    _serverController.text = config.serverUrl;
    // Tampilkan kredensial yang dinormalisasi: karakter full-width seperti ＠ akan langsung berubah menjadi half-width di halaman.
    _usernameController.text = config.authUsername;
    _passwordController.text = config.authPassword;
    _dirController.text = config.remoteDir;
    setState(() => _initialized = true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _serverFocus.dispose();
    _usernameFocus.dispose();
    _passwordFocus.dispose();
    _dirFocus.dispose();
    _serverController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _dirController.dispose();
    super.dispose();
  }

  WebDavConfig get _draftConfig {
    return WebDavConfig(
      serverUrl: _serverController.text.trim(),
      username: normalizeWebDavCredential(_usernameController.text).trim(),
      password: normalizeWebDavCredential(_passwordController.text),
      remoteDir: _dirController.text.trim().isEmpty
          ? WebDavConfig.defaultRemoteDir
          : _dirController.text.trim(),
    );
  }

  /// Perbaiki karakter full-width / zero-width di kotak input secara real-time, pengguna dapat langsung melihat perubahannya.
  void _normalizeFields() {
    final String username = normalizeWebDavCredential(_usernameController.text)
        .trim();
    final String password = normalizeWebDavCredential(_passwordController.text);
    if (username != _usernameController.text) {
      _usernameController.text = username;
    }
    if (password != _passwordController.text) {
      _passwordController.text = password;
    }
  }

  bool _validateDraft() {
    _normalizeFields();
    final Uri? uri = Uri.tryParse(_serverController.text.trim());
    if (uri == null ||
        !(uri.isScheme('http') || uri.isScheme('https')) ||
        uri.host.isEmpty) {
      _toast('Alamat server harus diawali http:// atau https://');
      return false;
    }
    if (_usernameController.text.trim().isEmpty) {
      _toast('Isi akun WebDAV');
      return false;
    }
    if (_passwordController.text.isEmpty) {
      _toast('Isi sandi aplikasi WebDAV');
      return false;
    }
    if (_draftConfig.hasUnsupportedCredential) {
      _toast('Akun atau sandi mengandung karakter tidak dikenal, gunakan input Inggris / half-width');
      return false;
    }
    return true;
  }

  Future<bool> _saveConfig({bool autoSync = true, bool showToast = true}) async {
    if (!_validateDraft()) {
      return false;
    }
    await ref
        .read(webDavSyncProvider.notifier)
        .updateConfig(_draftConfig, autoSync: autoSync);
    if (showToast) {
      _toast('Konfigurasi tersimpan');
    }
    return true;
  }

  Future<void> _testConnection() async {
    if (!_validateDraft() || _testing) {
      return;
    }
    setState(() => _testing = true);
    try {
      await ref
          .read(webDavSyncProvider.notifier)
          .testConnection(_draftConfig);
      _toast('Koneksi berhasil');
    } on WebDavException catch (error) {
      _toast(error.message);
    } catch (error) {
      _toast('Koneksi gagal: $error');
    } finally {
      if (mounted) {
        setState(() => _testing = false);
      }
    }
  }

  Future<void> _syncNow() async {
    // Gunakan input saat ini untuk menyimpan, hindari mengubah alamat namun disinkronkan ke server lama.
    final bool saved = await _saveConfig(autoSync: false, showToast: false);
    if (!saved || !mounted) {
      return;
    }
    final String message = await ref
        .read(webDavSyncProvider.notifier)
        .syncNow();
    if (mounted) {
      _toast(message);
    }
  }

  /// Mengganti strategi sinkronisasi; 'Timpa Cloud' akan menghapus catatan unik di cloud, konfirmasi ulang terlebih dahulu.
  Future<void> _selectStrategy(SyncStrategy strategy) async {
    if (strategy == SyncStrategy.localOverwrite) {
      final bool confirmed =
          await showDialog<bool>(
            context: context,
            builder: (BuildContext dialogContext) => AlertDialog(
              title: const Text('Timpa cloud dengan data lokal?'),
              content: const Text(
                'Sinkron berikutnya akan mengganti file cloud dengan favorit & riwayat tontonan perangkat ini, '
                'catatan yang hanya ada di cloud akan hilang dan tidak bisa dibatalkan.',
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('Batal'),
                ),
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: const Text('Konfirmasi Timpa'),
                ),
              ],
            ),
          ) ??
          false;
      if (!confirmed) {
        return;
      }
    }
    await ref.read(webDavSyncProvider.notifier).updateStrategy(strategy);
  }

  void _toast(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message, style: const TextStyle(fontSize: 13)),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final double horizontal = horizontalFormPadding(context);
    final AsyncValue<WebDavSyncState> asyncState = ref.watch(
      webDavSyncProvider,
    );
    final WebDavSyncState? syncState = asyncState.value;

    return Scaffold(
      backgroundColor: colors.page,
      body: AmbientGlow(
        child: Column(
          children: <Widget>[
            const PageHeader(title: 'Sinkronisasi Cloud WebDAV'),
            Expanded(
              child: !_initialized || syncState == null
                  ? const Center(child: CircularProgressIndicator())
                  : ListView(
                      padding: EdgeInsets.fromLTRB(
                        horizontal,
                        8,
                        horizontal,
                        36,
                      ),
                      children: <Widget>[
                        _StatusCard(
                          state: syncState,
                          onSync: _syncNow,
                          onTest: _testConnection,
                          testing: _testing,
                        ),
                        const SizedBox(height: 20),
                        const _SectionCaption('Setelan Server'),
                        _SectionCard(
                          children: <Widget>[
                            // Peringatan risiko HTTP plaintext berubah sesuai input secara real-time.
                            ValueListenableBuilder<TextEditingValue>(
                              valueListenable: _serverController,
                              builder: (
                                BuildContext context,
                                TextEditingValue _,
                                Widget? _,
                              ) => _FieldRow(
                                label: 'Alamat Server',
                                controller: _serverController,
                                focusNode: _serverFocus,
                                onTap: _onFieldTap,
                                onKeyEvent: _handleTvConfirmKey,
                                hint: WebDavConfig.defaultServerUrl,
                                keyboardType: TextInputType.url,
                                note: plaintextHttpWarning(
                                  _serverController.text,
                                ),
                              ),
                            ),
                            _FieldRow(
                              label: 'Akun',
                              controller: _usernameController,
                              focusNode: _usernameFocus,
                              onTap: _onFieldTap,
                              onKeyEvent: _handleTvConfirmKey,
                              hint: 'Email Login Jianguoyun',
                              keyboardType: TextInputType.emailAddress,
                            ),
                            _FieldRow(
                              label: 'Sandi Aplikasi',
                              controller: _passwordController,
                              focusNode: _passwordFocus,
                              onTap: _onFieldTap,
                              onKeyEvent: _handleTvConfirmKey,
                              hint: 'Sandi aplikasi yang dibuat di"Opsi Keamanan" Jianguoyun',
                              obscure: _obscurePassword,
                              suffix: IconButton(
                                tooltip: _obscurePassword ? 'Tampilkan sandi' : 'Sembunyikan sandi',
                                onPressed: () => setState(
                                  () => _obscurePassword = !_obscurePassword,
                                ),
                                icon: Icon(
                                  _obscurePassword
                                      ? Icons.visibility_off_outlined
                                      : Icons.visibility_outlined,
                                  size: 19,
                                  color: colors.textTertiary,
                                ),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints.tightFor(
                                  width: 36,
                                  height: 36,
                                ),
                              ),
                            ),
                            _FieldRow(
                              label: 'Folder Remote',
                              controller: _dirController,
                              focusNode: _dirFocus,
                              onTap: _onFieldTap,
                              onKeyEvent: _handleTvConfirmKey,
                              hint: WebDavConfig.defaultRemoteDir,
                              showDivider: false,
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        AppPillButton(
                          label: 'Simpan Konfigurasi',
                          icon: Icons.save_outlined,
                          expand: true,
                          height: 44,
                          radius: 12,
                          tone: AppButtonTone.tonal,
                          onPressed: () => _saveConfig(),
                        ),
                        const SizedBox(height: 22),
                        const _SectionCaption('Cara Sinkronisasi'),
                        _SectionCard(
                          children: <Widget>[
                            for (int i = 0; i < SyncMode.values.length; i++)
                              _ChoiceRow(
                                icon: _modeIcon(SyncMode.values[i]),
                                label: SyncMode.values[i].label,
                                description: SyncMode.values[i].description,
                                selected:
                                    syncState.settings.mode ==
                                    SyncMode.values[i],
                                showDivider: i < SyncMode.values.length - 1,
                                onTap: () => ref
                                    .read(webDavSyncProvider.notifier)
                                    .updateMode(SyncMode.values[i]),
                              ),
                          ],
                        ),
                        const SizedBox(height: 22),
                        const _SectionCaption('Strategi Sinkronisasi'),
                        _SectionCard(
                          children: <Widget>[
                            for (int i = 0; i < SyncStrategy.values.length; i++)
                              _ChoiceRow(
                                icon: _strategyIcon(SyncStrategy.values[i]),
                                label: SyncStrategy.values[i].label,
                                description: SyncStrategy.values[i].description,
                                selected:
                                    syncState.settings.strategy ==
                                    SyncStrategy.values[i],
                                showDivider: i < SyncStrategy.values.length - 1,
                                onTap: () =>
                                    _selectStrategy(SyncStrategy.values[i]),
                              ),
                          ],
                        ),
                        const SizedBox(height: 22),
                        const _SectionCaption('Isi Sinkronisasi'),
                        const _ScopeCard(),
                        const SizedBox(height: 24),
                        const _HelpSection(),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.state,
    required this.onSync,
    required this.onTest,
    required this.testing,
  });

  final WebDavSyncState state;
  final Future<void> Function() onSync;
  final Future<void> Function() onTest;
  final bool testing;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final bool configured = state.isConfigured;
    final bool syncing = state.syncing;

    final IconData icon;
    final Color iconColor;
    if (syncing) {
      icon = Icons.cloud_sync_rounded;
      iconColor = colors.brand;
    } else if (!configured) {
      icon = Icons.cloud_off_rounded;
      iconColor = colors.textTertiary;
    } else if (state.messageIsError) {
      icon = Icons.cloud_off_rounded;
      iconColor = colors.brand;
    } else if (state.settings.lastSyncAt != null) {
      icon = Icons.cloud_done_rounded;
      iconColor = colors.brand;
    } else {
      icon = Icons.cloud_queue_rounded;
      iconColor = colors.accentText;
    }

    final String title;
    if (syncing) {
      title = 'Menyinkronkan…';
    } else if (!configured) {
      title = 'Belum tersambung ke cloud';
    } else if (state.messageIsError) {
      title = 'Sinkronisasi gagal';
    } else if (state.settings.lastSyncAt != null) {
      title = 'Sinkronisasi cloud siap';
    } else {
      title = 'Terkonfigurasi, menunggu sinkron pertama';
    }

    final String subtitle;
    if (state.message.isNotEmpty) {
      subtitle = state.message;
    } else if (state.settings.lastSyncAt != null) {
      subtitle = 'Sinkron terakhir: ${_formatSyncTime(state.settings.lastSyncAt!)}';
    } else if (configured) {
      subtitle = 'Ketuk"Sinkron Sekarang" untuk mengunggah favorit & riwayat tontonan ke cloud';
    } else {
      subtitle = 'Isi info server di bawah; akun Jianguoyun langsung pakai sandi aplikasi';
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colors.hairline, width: 0.8),
        boxShadow: colors.softShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: iconColor.withValues(alpha: 0.12),
                ),
                child: syncing
                    ? Padding(
                        padding: const EdgeInsets.all(13),
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: iconColor,
                        ),
                      )
                    : Icon(icon, size: 24, color: iconColor),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 15.5,
                        height: 1.25,
                        fontWeight: FontWeight.w700,
                        color: colors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.35,
                        color: state.messageIsError
                            ? colors.brand
                            : colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: <Widget>[
              Expanded(
                child: AppPillButton(
                  label: syncing ? 'Menyinkronkan…' : 'Sinkron Sekarang',
                  icon: Icons.cloud_sync_rounded,
                  expand: true,
                  height: 42,
                  radius: 12,
                  onPressed: syncing ? null : onSync,
                ),
              ),
              const SizedBox(width: 10),
              AppPillButton(
                label: testing ? 'Menguji…' : 'Uji koneksi',
                tone: AppButtonTone.tonal,
                height: 42,
                radius: 12,
                horizontalPadding: 16,
                onPressed: testing ? null : onTest,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SectionCaption extends StatelessWidget {
  const _SectionCaption(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          height: 1.2,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.3,
          color: context.colors.textTertiary,
        ),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.hairline, width: 0.8),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }
}

class _FieldRow extends StatelessWidget {
  const _FieldRow({
    required this.label,
    required this.controller,
    required this.focusNode,
    required this.onTap,
    required this.onKeyEvent,
    required this.hint,
    this.obscure = false,
    this.suffix,
    this.keyboardType,
    this.showDivider = true,
    this.note,
  });

  final String label;
  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onTap;

  /// Focus luar membiarkan tombol konfirmasi berpindah (TV memunculkan keyboard), tidak meminta fokus.
  final FocusOnKeyEventCallback onKeyEvent;
  final String hint;
  final bool obscure;
  final Widget? suffix;
  final TextInputType? keyboardType;
  final bool showDivider;

  /// Petunjuk tetap di bawah kotak input (seperti risiko HTTP plaintext); null untuk tidak menampilkan.
  final String? note;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final String? note = this.note;
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 11, 12, 11),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  height: 1.2,
                  color: colors.textTertiary,
                ),
              ),
              const SizedBox(height: 5),
              Row(
                children: <Widget>[
                  Expanded(
                    // Focus luar hanya menerima gelembung tombol konfirmasi (memunculkan keyboard TV), tidak meminta fokus sendiri.
                    child: Focus(
                      canRequestFocus: false,
                      onKeyEvent: onKeyEvent,
                      child: TextField(
                        controller: controller,
                        focusNode: focusNode,
                        onTap: onTap,
                        obscureText: obscure,
                        keyboardType: keyboardType,
                        autocorrect: false,
                        enableSuggestions: false,
                        cursorColor: colors.brand,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.3,
                          color: colors.textPrimary,
                        ),
                        decoration: InputDecoration(
                          isDense: true,
                          border: InputBorder.none,
                          hintText: hint,
                          hintStyle: TextStyle(
                            fontSize: 13.5,
                            height: 1.3,
                            color: colors.textTertiary.withValues(alpha: 0.75),
                          ),
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                    ),
                  ),
                  ?suffix,
                ],
              ),
              if (note != null) ...<Widget>[
                const SizedBox(height: 6),
                Text(
                  note,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.3,
                    color: colors.accentText,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (showDivider)
          Divider(
            height: 0.8,
            thickness: 0.8,
            indent: 16,
            endIndent: 16,
            color: colors.hairline,
          ),
      ],
    );
  }
}

IconData _modeIcon(SyncMode mode) {
  return switch (mode) {
    SyncMode.manual => Icons.touch_app_outlined,
    SyncMode.daily => Icons.schedule_rounded,
    SyncMode.onChange => Icons.bolt_outlined,
  };
}

IconData _strategyIcon(SyncStrategy strategy) {
  return switch (strategy) {
    SyncStrategy.merge => Icons.merge_type_rounded,
    SyncStrategy.localOverwrite => Icons.cloud_upload_outlined,
  };
}

/// Baris pilihan tunggal: judul + satu baris penjelasan + lingkaran centang di kanan (dipakai bersama cara sinkron / strategi sinkron).
class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({
    required this.icon,
    required this.label,
    required this.description,
    required this.selected,
    required this.showDivider,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String description;
  final bool selected;
  final bool showDivider;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Column(
      children: <Widget>[
        InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
            child: Row(
              children: <Widget>[
                Icon(
                  icon,
                  size: 20,
                  color: selected ? colors.brand : colors.textSecondary,
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.25,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: colors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        description,
                        style: TextStyle(
                          fontSize: 11,
                          height: 1.35,
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Icon(
                  selected
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 21,
                  color: selected ? colors.brand : colors.textTertiary,
                ),
              ],
            ),
          ),
        ),
        if (showDivider)
          Divider(
            height: 0.8,
            thickness: 0.8,
            indent: 49,
            endIndent: 16,
            color: colors.hairline,
          ),
      ],
    );
  }
}

class _ScopeCard extends StatelessWidget {
  const _ScopeCard();

  static const List<(IconData, String, String)> _items =
      <(IconData, String, String)>[
        (Icons.star_outline_rounded, 'Daftar Favorit', 'Favorit / batal favorit tersinkron dua arah'),
        (Icons.history_rounded, 'Riwayat Tontonan', 'Sampai episode berapa & detik ke berapa'),
        (Icons.delete_outline_rounded, 'Hapus Catatan', 'Tanda hapus diteruskan ke perangkat lain'),
      ];

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return _SectionCard(
      children: <Widget>[
        for (int i = 0; i < _items.length; i++)
          Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              12,
              16,
              i == _items.length - 1 ? 14 : 6,
            ),
            child: Row(
              children: <Widget>[
                Icon(_items[i].$1, size: 18, color: colors.textSecondary),
                const SizedBox(width: 12),
                Text(
                  _items[i].$2,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.3,
                    fontWeight: FontWeight.w500,
                    color: colors.textPrimary,
                  ),
                ),
                const Spacer(),
                Text(
                  _items[i].$3,
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.3,
                    color: colors.textTertiary,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _HelpSection extends StatelessWidget {
  const _HelpSection();

  static const List<(String, String)> _notes = <(String, String)>[
    (
      'Cara mendapat sandi aplikasi Jianguoyun',
      'Di web: avatar kanan atas →"Info Akun" →"Opsi Keamanan" →"Tambah Aplikasi", buat sandi khusus. Alamat server tetap '
          'https://dav.jianguoyun.com/dav/, akun isi email login(pakai @ half-width, @ full-width dikonversi otomatis), sandi isi sandi aplikasi(bukan sandi login web).',
    ),
    (
      'WebDAV Umum',
      'Penyedia lain seperti Nextcloud, Synology, Alist juga bisa: isi alamat WebDAV & akunnya, folder remote otomatis dibuat bila belum ada.',
    ),
    (
      'Keamanan & Privasi',
      'Akun & sandi aplikasi hanya tersimpan di perangkat; cloud hanya menyimpan satu watch-sync.json berisi judul drama, jumlah episode & progres pemutaran, tanpa info akun apa pun.',
    ),
    (
      'Gabung Multi-Perangkat',
      'Drama yang sama otomatis mengambil catatan terbaru berdasar"waktu tonton / favorit terakhir"; batal favorit & hapus catatan disinkron sebagai tanda hapus, tidak akan"bangkit" dari perangkat lama.'
          'Memilih"Timpa cloud dengan data lokal" tidak menggabungkan, data perangkat langsung mengganti file cloud.',
    ),
    (
      'Kuota gratis',
      'Akun gratis Jianguoyun membatasi trafik unggah & jumlah permintaan. Progres tontonan terus diperbarui saat memutar; untuk sinkron sering pilih"Sinkron otomatis harian".',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const _SectionCaption('Keterangan'),
        for (final (String title, String body) note in _notes)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  note.$1,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.3,
                    fontWeight: FontWeight.w600,
                    color: colors.textPrimary.withValues(alpha: 0.9),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  note.$2,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.55,
                    color: colors.textTertiary,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

String _formatSyncTime(DateTime time) {
  final DateTime now = DateTime.now();
  final Duration diff = now.difference(time);
  if (diff.inSeconds < 60) {
    return 'Baru saja';
  }
  if (diff.inMinutes < 60) {
    return '${diff.inMinutes} menit lalu';
  }
  if (diff.inHours < 24) {
    return '${diff.inHours} jam lalu';
  }
  String two(int value) => value.toString().padLeft(2, '0');
  if (diff.inDays < 7) {
    return '${diff.inDays} hari lalu · ${two(time.hour)}:${two(time.minute)}';
  }
  return '${time.year}/${two(time.month)}/${two(time.day)} '
      '${two(time.hour)}:${two(time.minute)}';
}
