import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../config/api_config.dart';
import '../../../config/app_theme.dart';
import '../../../services/infrastructure/api_client.dart';
import '../../../widgets/school/school_ui.dart';

/// Super admin: tell the apps which version is the newest in each store and
/// which one is the oldest still allowed, and push "update available" to
/// every device (old installs only learn about updates that way).
class AppVersionsScreen extends StatefulWidget {
  const AppVersionsScreen({super.key});

  @override
  State<AppVersionsScreen> createState() => _AppVersionsScreenState();
}

class _AppVersionsScreenState extends State<AppVersionsScreen> {
  final _api = ApiClient();
  final _c = {
    for (final p in ['android', 'windows'])
      for (final f in ['latestVersion', 'minVersion']) '$p.$f': TextEditingController(),
  };
  final _message = TextEditingController();
  bool _loading = true;
  bool _saving = false;
  String? _error;
  String _thisApp = '';
  DateTime? _updatedAt;

  String get _url => '${ApiConfig.baseUrl}/app/version';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    _message.dispose();
    super.dispose();
  }

  Map<String, dynamic> _decode(dynamic r) {
    final body = jsonDecode(r.body as String) as Map<String, dynamic>;
    if (r.statusCode >= 400 || body['success'] == false) throw Exception(body['message'] ?? 'Request failed');
    return Map<String, dynamic>.from(body['data'] as Map? ?? {});
  }

  Future<void> _load() async {
    try {
      final info = await PackageInfo.fromPlatform();
      final d = _decode(await _api.get(_url));
      setState(() {
        _thisApp = '${info.version}+${info.buildNumber}';
        for (final p in ['android', 'windows']) {
          final m = Map<String, dynamic>.from(d[p] as Map? ?? {});
          _c['$p.latestVersion']!.text = '${m['latestVersion'] ?? ''}';
          _c['$p.minVersion']!.text = '${m['minVersion'] ?? ''}';
        }
        _message.text = '${d['message'] ?? ''}';
        _updatedAt = parseDate(d['updatedAt']);
        _loading = false;
      });
    } catch (e) {
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final body = {
        for (final p in ['android', 'windows'])
          p: {
            'latestVersion': _c['$p.latestVersion']!.text.trim(),
            'minVersion': _c['$p.minVersion']!.text.trim(),
          },
        'message': _message.text.trim(),
      };
      _decode(await _api.put(_url, body: body));
      if (mounted) showSnack(context, 'Saved. Apps check on start and every few hours.');
      await _load();
    } catch (e) {
      if (mounted) showSnack(context, e.toString().replaceFirst('Exception: ', ''), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _announce() async {
    final ok = await confirm(
      context,
      title: 'Tell every device about the update?',
      message: 'Sends a push notification to every user with notifications on, including people on old versions that do not check for updates yet. Send it once per release.',
      confirmLabel: 'Send',
    );
    if (!ok) return;
    try {
      final d = _decode(await _api.post('$_url/announce', body: {
        if (_message.text.trim().isNotEmpty) 'message': _message.text.trim(),
      }));
      if (mounted) showSnack(context, 'Sent to ${d['sent'] ?? 0} of ${d['devices'] ?? 0} devices');
    } catch (e) {
      if (mounted) showSnack(context, e.toString().replaceFirst('Exception: ', ''), error: true);
    }
  }

  Widget _store(String p, String name, IconData icon) => SectionCard(
        icon: icon,
        title: name,
        child: Column(children: [
          TextField(
            controller: _c['$p.latestVersion'],
            decoration: const InputDecoration(labelText: 'Newest version in the store', hintText: 'e.g. 1.8.0+47', helperText: 'Older apps show "A new version is available" (can be dismissed).'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _c['$p.minVersion'],
            decoration: const InputDecoration(labelText: 'Oldest version still allowed', hintText: 'e.g. 1.8.0', helperText: 'Older apps are blocked until they update. Leave empty to never block.'),
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.getBackgroundColor(context),
      appBar: AppBar(title: const Text('App updates')),
      bottomNavigationBar: _loading || _error != null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton.icon(
                  onPressed: _saving ? null : _save,
                  icon: const Icon(Icons.check),
                  label: const Text('Save versions'),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                ),
              ),
            ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? ErrorRetry(message: _error!, onRetry: () { setState(() { _loading = true; _error = null; }); _load(); })
              : SchoolPage(maxWidth: 720, children: [
                  InfoBanner(
                    text: 'After a new version is live in the store, enter its number here. '
                        'Versions look like 1.8.0 or 1.8.0+47 (the number after + is the build). '
                        'This app is $_thisApp.${_updatedAt != null ? ' Last changed ${fmtDateTime(_updatedAt)}.' : ''}',
                  ),
                  _store('android', 'Android · Google Play', Icons.android),
                  _store('windows', 'Windows · Microsoft Store', Icons.desktop_windows_outlined),
                  SectionCard(
                    icon: Icons.campaign_outlined,
                    title: 'What is new',
                    subtitle: 'Shown in the update message and the push notification.',
                    child: TextField(controller: _message, maxLength: 500, minLines: 2, maxLines: 4, decoration: const InputDecoration(hintText: 'e.g. Schools now choose and pay per course.')),
                  ),
                  SectionCard(
                    icon: Icons.notifications_active_outlined,
                    title: 'Reach old versions',
                    subtitle: 'Apps from before this feature do not check for updates. A push notification is the only way to reach them.',
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(onPressed: _announce, icon: const Icon(Icons.send_outlined), label: const Text('Send "update available" to all devices')),
                    ),
                  ),
                ]),
    );
  }
}
