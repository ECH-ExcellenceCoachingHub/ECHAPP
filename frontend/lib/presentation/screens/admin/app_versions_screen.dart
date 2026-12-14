import 'dart:convert';

import 'dart:async';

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
  bool _email = true;
  Map<String, dynamic>? _last; // last announcement: status, counts, errors
  Timer? _poll;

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
    _poll?.cancel();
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
      await _loadStatus();
    } catch (e) {
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _loadStatus() async {
    try {
      final r = await _api.get('$_url/announce');
      final body = jsonDecode(r.body) as Map<String, dynamic>;
      final d = body['data'] is Map ? Map<String, dynamic>.from(body['data'] as Map) : null;
      if (!mounted) return;
      setState(() => _last = d);
      _poll?.cancel();
      if (d?['status'] == 'sending') _poll = Timer(const Duration(seconds: 3), _loadStatus);
    } catch (_) {/* status is a nice-to-have */}
  }

  Future<bool> _save({bool quiet = false}) async {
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
      if (mounted && !quiet) showSnack(context, 'Saved. Apps check on start and every hour.');
      await _load();
      return true;
    } catch (e) {
      if (mounted) showSnack(context, e.toString().replaceFirst('Exception: ', ''), error: true);
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _announce() async {
    final ok = await confirm(
      context,
      title: 'Tell every user about the update?',
      message: 'Sends a push notification to every phone (old versions too), adds it to every user\'s notifications in the app'
          '${_email ? ', and emails every user' : ''}. Send it once per release, after the new version is live in the store.',
      confirmLabel: 'Send',
    );
    if (!ok) return;
    // The apps compare against the saved version, so save what is on screen first.
    if (!await _save(quiet: true)) return;
    try {
      _decode(await _api.post('$_url/announce', body: {
        if (_message.text.trim().isNotEmpty) 'message': _message.text.trim(),
        'email': _email,
      }));
      if (mounted) showSnack(context, 'Sending to everyone now. Progress is shown below.');
      await _loadStatus();
    } catch (e) {
      if (mounted) showSnack(context, e.toString().replaceFirst('Exception: ', ''), error: true);
    }
  }

  Widget _statusView(Map<String, dynamic> a) {
    final muted = AppTheme.getSecondaryTextColor(context);
    final sending = a['status'] == 'sending';
    final started = parseDate(a['startedAt']);
    String n(dynamic v) => '${v ?? 0}';
    final lines = <String>[
      'Phones (topic "general", every install): ${a['topic'] ?? (sending ? '…' : 'not sent')}',
      'Phones by token: ${n(a['sent'])} delivered of ${n(a['devices'])}${(a['failed'] ?? 0) > 0 ? ', ${n(a['failed'])} failed' : ''}'
          '${(a['removedTokens'] ?? 0) > 0 ? ' (${n(a['removedTokens'])} old tokens removed)' : ''}',
      'In-app notifications: ${n(a['inApp'])} users',
      if (a['email'] == true) 'Emails: ${n(a['emails'])}',
    ];
    final errors = [a['pushError'], a['emailError'], a['error']].where((e) => e != null && '$e'.isNotEmpty).toList();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: AppTheme.primary.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          if (sending) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) else Icon(a['status'] == 'done' ? Icons.check_circle : Icons.error_outline, size: 18, color: a['status'] == 'done' ? Colors.green : Colors.red),
          const SizedBox(width: 8),
          Expanded(child: Text('${sending ? 'Sending' : 'Last sent'}${started != null ? ' · ${fmtDateTime(started)}' : ''}${a['version'] != null ? ' · v${a['version']}' : ''}', style: const TextStyle(fontWeight: FontWeight.w700))),
        ]),
        const SizedBox(height: 6),
        for (final l in lines) Padding(padding: const EdgeInsets.only(top: 2), child: Text(l, style: TextStyle(fontSize: 12.5, color: muted))),
        for (final e in errors) Padding(padding: const EdgeInsets.only(top: 4), child: Text('⚠ $e', style: const TextStyle(fontSize: 12.5, color: Colors.red))),
      ]),
    );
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
                    title: 'Tell every user',
                    subtitle: 'Push to every phone (old versions too), a notification inside the app (Windows included), and email.',
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: _email,
                        onChanged: (v) => setState(() => _email = v),
                        title: const Text('Also send an email to every user'),
                        subtitle: const Text('Reaches people who turned notifications off or have not opened the app.'),
                      ),
                      const SizedBox(height: 8),
                      FilledButton.icon(
                        onPressed: _last?['status'] == 'sending' || _saving ? null : _announce,
                        icon: const Icon(Icons.send_outlined),
                        label: const Text('Save and tell every user'),
                      ),
                      if (_last != null) ...[const SizedBox(height: 14), _statusView(_last!)],
                    ]),
                  ),
                ]),
    );
  }
}
