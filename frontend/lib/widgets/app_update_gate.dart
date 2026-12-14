import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/api_config.dart';
import '../config/app_theme.dart';

/// What the server says about this install.
class AppUpdateInfo {
  const AppUpdateInfo({
    required this.required,
    required this.available,
    required this.current,
    this.latest,
    this.storeUrl,
    this.webStoreUrl,
    this.message = '',
  });

  final bool required;
  final bool available;
  final String current;
  final String? latest;
  final String? storeUrl;
  final String? webStoreUrl;
  final String message;
}

/// Asks the backend (GET /api/app/version) whether a newer app is out.
/// ECH sets the latest / minimum version per store in the admin app.
class AppUpdateService {
  AppUpdateService._();
  static final instance = AppUpdateService._();

  static const _checkEvery = Duration(hours: 1);
  static const _snooze = Duration(days: 1);
  DateTime? _lastCheck;

  /// Bumped when an "update available" push or bell item arrives: the gate
  /// checks again at once and shows the banner even if it was dismissed.
  final recheck = ValueNotifier<int>(0);

  void requestCheck() => recheck.value++;

  /// From a tapped "update available" notification: open the store for this
  /// device, whether or not the server's check says an update is needed.
  Future<bool> openStoreForThisDevice() async {
    requestCheck();
    final p = platform;
    if (p == null) return false;
    String? storeUrl;
    String? webUrl;
    try {
      final r = await http.get(Uri.parse('${ApiConfig.baseUrl}/app/version')).timeout(const Duration(seconds: 10));
      final store = ((jsonDecode(r.body) as Map)['data'] as Map? ?? {})[p] as Map? ?? {};
      storeUrl = store['storeUrl'] as String?;
      webUrl = store['webStoreUrl'] as String?;
    } catch (_) {/* fall back to the built-in links */}
    storeUrl ??= switch (p) {
      'android' => 'market://details?id=com.excellencecoachinghub.app',
      'windows' => 'ms-windows-store://pdp/?productid=9NW5V60BNHNN',
      _ => null,
    };
    webUrl ??= switch (p) {
      'android' => 'https://play.google.com/store/apps/details?id=com.excellencecoachinghub.app',
      'windows' => 'https://apps.microsoft.com/detail/9NW5V60BNHNN',
      _ => null,
    };
    return openStore(AppUpdateInfo(required: false, available: true, current: '', storeUrl: storeUrl, webStoreUrl: webUrl));
  }

  /// android / windows / ios, or null where updates come another way (web, desktop dev builds).
  static String? get platform {
    if (kIsWeb) return null;
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => 'android',
      TargetPlatform.windows => 'windows',
      TargetPlatform.iOS => 'ios',
      _ => null,
    };
  }

  /// Null when there is nothing to say (or the check failed: never block on errors).
  Future<AppUpdateInfo?> check({bool force = false, bool ignoreSnooze = false}) async {
    final p = platform;
    if (p == null) return null;
    if (!force && _lastCheck != null && DateTime.now().difference(_lastCheck!) < _checkEvery) return null;
    _lastCheck = DateTime.now();
    try {
      final info = await PackageInfo.fromPlatform();
      final current = info.buildNumber.isEmpty ? info.version : '${info.version}+${info.buildNumber}';
      final uri = Uri.parse('${ApiConfig.baseUrl}/app/version').replace(queryParameters: {'platform': p, 'version': current});
      final r = await http.get(uri).timeout(const Duration(seconds: 12));
      if (r.statusCode != 200) return null;
      final data = (jsonDecode(r.body) as Map)['data'] as Map? ?? {};
      final update = data['update'] as Map? ?? {};
      final store = data[p] as Map? ?? {};
      final result = AppUpdateInfo(
        required: update['required'] == true,
        available: update['available'] == true,
        current: current,
        latest: store['latestVersion'] as String?,
        storeUrl: store['storeUrl'] as String?,
        webStoreUrl: store['webStoreUrl'] as String?,
        message: '${data['message'] ?? ''}',
      );
      if (!result.required && !result.available) return null;
      if (!result.required && !ignoreSnooze && await _snoozed(result.latest)) return null;
      return result;
    } catch (e) {
      debugPrint('[app-update] check failed: $e');
      return null;
    }
  }

  Future<bool> _snoozed(String? latest) async {
    final prefs = await SharedPreferences.getInstance();
    final at = prefs.getInt('app_update_snooze_${latest ?? ''}');
    return at != null && DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(at)) < _snooze;
  }

  Future<void> snooze(String? latest) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('app_update_snooze_${latest ?? ''}', DateTime.now().millisecondsSinceEpoch);
  }

  /// Opens the store page (app store link first, web page if that fails).
  Future<bool> openStore(AppUpdateInfo info) async {
    for (final link in [info.storeUrl, info.webStoreUrl]) {
      if (link == null || link.isEmpty) continue;
      try {
        if (await launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication)) return true;
      } catch (_) {/* try the next link */}
    }
    return false;
  }
}

/// Wraps the whole app (MaterialApp builder): checks for a new version on
/// start and when the app comes back to the foreground.
///   required  → full-screen "Update required" page that cannot be dismissed
///   available → banner at the bottom with "Update" and "Later"
class AppUpdateGate extends StatefulWidget {
  const AppUpdateGate({super.key, required this.child});
  final Widget child;

  @override
  State<AppUpdateGate> createState() => _AppUpdateGateState();
}

class _AppUpdateGateState extends State<AppUpdateGate> with WidgetsBindingObserver {
  AppUpdateInfo? _info;
  bool _hidden = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppUpdateService.instance.recheck.addListener(_onRecheck);
    // Let the first screen settle before asking.
    Future.delayed(const Duration(seconds: 3), () => _check(force: true));
  }

  @override
  void dispose() {
    AppUpdateService.instance.recheck.removeListener(_onRecheck);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _onRecheck() => _check(force: true, ignoreSnooze: true);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check(force: _info?.required == true);
  }

  Future<void> _check({bool force = false, bool ignoreSnooze = false}) async {
    final info = await AppUpdateService.instance.check(force: force, ignoreSnooze: ignoreSnooze);
    if (!mounted) return;
    if (info == null) {
      // A required update stays until the new version is installed.
      if (force && _info?.required == true) setState(() => _info = null);
      return;
    }
    setState(() {
      _info = info;
      _hidden = false;
    });
  }

  Future<void> _update() async {
    final info = _info;
    if (info == null) return;
    final ok = await AppUpdateService.instance.openStore(info);
    if (!ok && mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(_t(context, 'Open the store and search for ECH to update.'))));
    }
  }

  Future<void> _later() async {
    await AppUpdateService.instance.snooze(_info?.latest);
    if (mounted) setState(() => _hidden = true);
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    return Stack(children: [
      widget.child,
      if (info != null && info.required) Positioned.fill(child: _RequiredPage(info: info, onUpdate: _update)),
      if (info != null && !info.required && !_hidden)
        Positioned(
          left: 12,
          right: 12,
          bottom: 12,
          child: SafeArea(top: false, child: _Banner(info: info, onUpdate: _update, onLater: _later)),
        ),
    ]);
  }
}

String _storeName() => switch (AppUpdateService.platform) {
      'android' => 'Play Store',
      'windows' => 'Microsoft Store',
      'ios' => 'App Store',
      _ => 'store',
    };

/// Tiny English → Kinyarwanda table for the update texts (the app language is not loaded this high up).
String _t(BuildContext context, String en) {
  final rw = Localizations.maybeLocaleOf(context)?.languageCode == 'rw';
  if (!rw) return en;
  const m = {
    'Update required': 'Ugomba kuvugurura porogaramu',
    'A new version of ECH is available': 'Verisiyo nshya ya ECH irahari',
    'This version of ECH is too old to keep working. Install the new version to continue.':
        'Iyi verisiyo ya ECH ishaje cyane. Shyiramo verisiyo nshya kugira ngo ukomeze.',
    'Update now': 'Vugurura ubu',
    'Update': 'Vugurura',
    'Later': 'Nyuma',
    'Open the store and search for ECH to update.': 'Fungura iduka ushakishe ECH kugira ngo uvugurure.',
    'Your version': 'Verisiyo ufite',
    'New version': 'Verisiyo nshya',
  };
  return m[en] ?? en;
}

class _RequiredPage extends StatelessWidget {
  const _RequiredPage({required this.info, required this.onUpdate});
  final AppUpdateInfo info;
  final VoidCallback onUpdate;

  @override
  Widget build(BuildContext context) {
    final muted = AppTheme.getSecondaryTextColor(context);
    return Material(
      color: AppTheme.getBackgroundColor(context),
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  width: 88,
                  height: 88,
                  decoration: BoxDecoration(color: AppTheme.primary.withValues(alpha: 0.1), shape: BoxShape.circle),
                  child: const Icon(Icons.system_update_rounded, size: 44, color: AppTheme.primary),
                ),
                const SizedBox(height: 20),
                Text(_t(context, 'Update required'), textAlign: TextAlign.center, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppTheme.getTextColor(context))),
                const SizedBox(height: 10),
                Text(
                  _t(context, 'This version of ECH is too old to keep working. Install the new version to continue.'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: muted, height: 1.45),
                ),
                if (info.message.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(info.message, textAlign: TextAlign.center, style: TextStyle(color: AppTheme.getTextColor(context), height: 1.4)),
                ],
                const SizedBox(height: 16),
                Text(
                  '${_t(context, 'Your version')}: ${info.current}${info.latest != null ? '   ·   ${_t(context, 'New version')}: ${info.latest}' : ''}',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, color: muted),
                ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: onUpdate,
                  icon: const Icon(Icons.download_rounded),
                  label: Text('${_t(context, 'Update now')} · ${_storeName()}'),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.info, required this.onUpdate, required this.onLater});
  final AppUpdateInfo info;
  final VoidCallback onUpdate;
  final VoidCallback onLater;

  @override
  Widget build(BuildContext context) {
    final muted = AppTheme.getSecondaryTextColor(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Material(
          elevation: 8,
          borderRadius: BorderRadius.circular(16),
          color: AppTheme.getCardColor(context),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                const Icon(Icons.system_update_rounded, color: AppTheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(_t(context, 'A new version of ECH is available'), style: TextStyle(fontWeight: FontWeight.w700, color: AppTheme.getTextColor(context))),
                    const SizedBox(height: 2),
                    Text(
                      info.message.isNotEmpty ? info.message : '${_t(context, 'New version')}: ${info.latest ?? ''} · ${_storeName()}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, color: muted),
                    ),
                  ]),
                ),
              ]),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                TextButton(onPressed: onLater, child: Text(_t(context, 'Later'))),
                const SizedBox(width: 4),
                FilledButton(onPressed: onUpdate, child: Text(_t(context, 'Update'))),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}
