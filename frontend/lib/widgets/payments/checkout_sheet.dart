import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/api/checkout_service.dart';

/// Pays for something through iTechPay and waits until the money arrives.
///
/// Returns the final [CheckoutState] (check `isPaid`), or null when the user
/// closed the sheet before paying. If the user closes it while a payment is
/// still waiting, the server keeps checking and unlocks the item by itself.
Future<CheckoutState?> showCheckoutSheet(
  BuildContext context, {
  required CheckoutItem item,
  required String title,
  required num amount,
  String? subtitle,
  String? accessText,
  String? defaultPhone,
  String? defaultEmail,
  CheckoutService? service,
}) {
  return showModalBottomSheet<CheckoutState>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: CheckoutSheet(
        item: item,
        title: title,
        subtitle: subtitle,
        accessText: accessText,
        amount: amount,
        defaultPhone: defaultPhone,
        defaultEmail: defaultEmail,
        service: service ?? CheckoutService(),
      ),
    ),
  );
}

String formatRwf(num v) {
  final s = v.round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return 'RWF $b';
}

/// Rwandan number → MTN or Airtel method id, or null.
String? methodForPhone(String phone) {
  var p = phone.replaceAll(RegExp(r'[\s\-().+]'), '');
  if (p.startsWith('250') && p.length == 12) p = '0${p.substring(3)}';
  if (p.length == 9 && !p.startsWith('0')) p = '0$p';
  if (RegExp(r'^07[89]\d{7}$').hasMatch(p)) return 'mtn_momo';
  if (RegExp(r'^07[23]\d{7}$').hasMatch(p)) return 'airtel_money';
  return null;
}

class CheckoutSheet extends StatefulWidget {
  final CheckoutItem item;
  final String title;
  final String? subtitle;
  /// How long it opens, shown on the confirmation: "1 month · until 1/2/2027".
  final String? accessText;
  final num amount;
  final String? defaultPhone;
  final String? defaultEmail;
  final CheckoutService service;

  const CheckoutSheet({
    super.key,
    required this.item,
    required this.title,
    required this.amount,
    required this.service,
    this.subtitle,
    this.accessText,
    this.defaultPhone,
    this.defaultEmail,
  });

  @override
  State<CheckoutSheet> createState() => _CheckoutSheetState();
}

enum _Step { form, waiting, done }

class _CheckoutSheetState extends State<CheckoutSheet> {
  static const _pollEvery = Duration(seconds: 4);

  final _phone = TextEditingController();
  final _email = TextEditingController();
  List<PaymentMethodOption> _methods = PaymentMethodOption.defaults;
  String _method = 'mtn_momo';
  _Step _step = _Step.form;
  bool _busy = false;
  String? _error;
  CheckoutState? _state;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _phone.text = widget.defaultPhone ?? '';
    _email.text = widget.defaultEmail ?? '';
    _method = methodForPhone(_phone.text) ?? 'mtn_momo';
    widget.service.methods().then((m) {
      if (!mounted) return;
      setState(() {
        _methods = m;
        if (!m.any((x) => x.id == _method && x.enabled)) {
          _method = m.firstWhere((x) => x.enabled, orElse: () => m.first).id;
        }
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _phone.dispose();
    _email.dispose();
    super.dispose();
  }

  bool get _isCard => _method == 'card';
  bool get _rw => Localizations.maybeLocaleOf(context)?.languageCode == 'rw';
  String _t(String en, String rw) => _rw ? rw : en;

  /// Checks the number, then asks "Are you sure?" with what, how long, how much
  /// and from where, before any prompt is sent.
  Future<void> _confirmAndPay() async {
    if (_busy) return;
    final where = _isCard ? _email.text.trim() : _phone.text.trim();
    if (!_isCard && methodForPhone(where) == null) {
      setState(() => _error = _t('Enter a valid MTN or Airtel number, like 0788123456.', 'Andika nimero nzima ya MTN cyangwa Airtel, nka 0788123456.'));
      return;
    }
    if (_isCard && !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(where)) {
      setState(() => _error = _t('Enter a valid email for the receipt.', 'Andika email nzima yo kohererezaho inyemezabwishyu.'));
      return;
    }
    setState(() => _error = null);
    final method = _methods.where((m) => m.id == _method).map((m) => m.label).firstOrNull ?? _method;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final t = Theme.of(ctx).textTheme;
        final cs = Theme.of(ctx).colorScheme;
        Widget row(String k, String v, {bool strong = false}) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 96, child: Text(k, style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant))),
                Expanded(child: Text(v, style: (strong ? t.titleMedium : t.bodyMedium)?.copyWith(fontWeight: strong ? FontWeight.w800 : FontWeight.w600))),
              ]),
            );
        return AlertDialog(
          key: const Key('checkout-confirm'),
          title: Text(_t('Confirm your payment', 'Emeza ubwishyu bwawe')),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            row(_t('You pay', 'Wishyura'), formatRwf(widget.amount), strong: true),
            row(_t('For', 'Ibyo ugura'), [widget.title, if (widget.subtitle != null) widget.subtitle!].join('\n')),
            if (widget.accessText != null) row(_t('Access', 'Igihe'), widget.accessText!),
            row(_t('Pay with', 'Wishyura na'), '$method · $where'),
            const SizedBox(height: 10),
            Text(
              _isCard
                  ? _t('A secure card page will open.', 'Hazafunguka urupapuro rwizewe rw\'ikarita.')
                  : _t('A prompt will come on $where. Enter your PIN to approve.', 'Urabona ubutumwa kuri $where. Shyiramo PIN yawe wemeze.'),
              style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ]),
          actionsAlignment: MainAxisAlignment.spaceBetween,
          actions: [
            TextButton(key: const Key('checkout-change'), onPressed: () => Navigator.pop(ctx, false), child: Text(_t('Change', 'Hindura'))),
            FilledButton.icon(
              key: const Key('checkout-confirm-pay'),
              onPressed: () => Navigator.pop(ctx, true),
              icon: const Icon(Icons.lock_outline, size: 18),
              label: Text(_t('Confirm & pay', 'Emeza wishyure')),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
            ),
          ],
        );
      },
    );
    if (ok == true && mounted) await _pay();
  }

  Future<void> _pay() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final s = await widget.service.start(
        widget.item,
        method: _method,
        phone: _isCard ? null : _phone.text,
        email: _isCard ? _email.text : null,
      );
      if (!mounted) return;
      setState(() {
        _state = s;
        _step = _Step.waiting;
      });
      if (s.paymentUrl != null) _openCardPage(s.paymentUrl!);
      _startPolling();
    } on CheckoutException catch (e) {
      if (!mounted) return;
      // A payment for this is already running: wait on it instead.
      if (e.payment != null && e.payment!['reference'] != null) {
        setState(() {
          _state = CheckoutState.fromJson(e.payment!, message: e.message);
          _step = _state!.isPending ? _Step.waiting : _Step.done;
        });
        if (_state!.isPending) _startPolling();
      } else {
        setState(() => _error = e.message);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openCardPage(String url) async {
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not open the card payment page.');
    }
  }

  void _startPolling() {
    _timer?.cancel();
    _timer = Timer.periodic(_pollEvery, (_) => _check());
  }

  Future<void> _check() async {
    final ref = _state?.reference;
    if (ref == null || ref.isEmpty) return;
    try {
      final s = await widget.service.status(ref);
      if (!mounted) return;
      setState(() {
        _state = s;
        if (!s.isPending) {
          _step = _Step.done;
          _timer?.cancel();
        }
      });
    } catch (_) {
      // Network hiccup: keep waiting; the server keeps checking too.
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: switch (_step) {
          _Step.form => _form(context),
          _Step.waiting => _waiting(context),
          _Step.done => _done(context),
        },
      ),
    );
  }

  Widget _header(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.title, style: t.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
        if (widget.subtitle != null) ...[
          const SizedBox(height: 4),
          Text(widget.subtitle!, style: t.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ],
        if (widget.accessText != null) ...[
          const SizedBox(height: 2),
          Text(widget.accessText!, style: t.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ],
        const SizedBox(height: 12),
        Text(formatRwf(widget.amount), style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.primary)),
        const SizedBox(height: 16),
      ],
    );
  }

  Widget _form(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(context),
        Text(_t('Pay with', 'Wishyura na'), style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final m in _methods)
              ChoiceChip(
                label: Text(m.label),
                avatar: Icon(
                  m.id == 'card' ? Icons.credit_card : Icons.phone_android,
                  size: 18,
                ),
                selected: _method == m.id,
                onSelected: m.enabled && !_busy ? (_) => setState(() { _method = m.id; _error = null; }) : null,
              ),
          ],
        ),
        const SizedBox(height: 16),
        if (_isCard)
          TextField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            enabled: !_busy,
            decoration: const InputDecoration(
              labelText: 'Email for the receipt',
              prefixIcon: Icon(Icons.email_outlined),
              border: OutlineInputBorder(),
            ),
          )
        else
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            enabled: !_busy,
            onChanged: (v) {
              final m = methodForPhone(v);
              if (m != null && m != _method && _methods.any((x) => x.id == m && x.enabled)) setState(() => _method = m);
            },
            decoration: InputDecoration(
              labelText: _method == 'airtel_money' ? 'Airtel Money number' : 'MTN MoMo number',
              hintText: '07XXXXXXXX',
              prefixIcon: const Icon(Icons.phone_outlined),
              border: const OutlineInputBorder(),
            ),
          ),
        const SizedBox(height: 8),
        Text(
          _isCard
              ? _t('You will finish the payment on a secure card page (Pesapal).', 'Uzarangiriza kwishyura ku rupapuro rwizewe rw\'ikarita (Pesapal).')
              : _t('You will get a prompt on this phone. Enter your mobile money PIN to approve.', 'Urabona ubutumwa kuri iyi telefoni. Shyiramo PIN ya mobile money wemeze.'),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          _notice(context, _error!, cs.error, Icons.error_outline),
        ],
        const SizedBox(height: 20),
        FilledButton.icon(
          key: const Key('checkout-pay'),
          onPressed: _busy ? null : _confirmAndPay,
          icon: _busy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Icon(Icons.lock_outline),
          label: Text(_busy ? _t('Starting…', 'Biratangira…') : '${_t('Pay', 'Ishyura')} ${formatRwf(widget.amount)}'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        ),
      ],
    );
  }

  Widget _waiting(BuildContext context) {
    final s = _state!;
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final card = s.paymentUrl != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(context),
        const Center(child: SizedBox(width: 48, height: 48, child: CircularProgressIndicator())),
        const SizedBox(height: 20),
        Text(
          card ? _t('Finish the payment on the card page', 'Rangiza kwishyura ku rupapuro rw\'ikarita') : _t('Check your phone', 'Reba kuri telefoni yawe'),
          textAlign: TextAlign.center,
          style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          card
              ? 'When the card page says the payment is done, come back here. This updates by itself.'
              : _t('A prompt was sent to ${s.phone ?? 'your phone'}. Enter your PIN to approve ${formatRwf(s.amount)}. This updates by itself.',
                  'Ubutumwa bwoherejwe kuri ${s.phone ?? 'telefoni yawe'}. Shyiramo PIN yawe wemeze ${formatRwf(s.amount)}. Iyi paji irihindura yonyine.'),
          textAlign: TextAlign.center,
          style: t.bodyMedium,
        ),
        if (!card && s.paymentMethod == 'mtn_momo') ...[
          const SizedBox(height: 8),
          Text('No prompt? Dial *182*7*1# to see pending approvals.',
              textAlign: TextAlign.center, style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        ],
        const SizedBox(height: 20),
        if (card)
          OutlinedButton.icon(
            onPressed: () => _openCardPage(s.paymentUrl!),
            icon: const Icon(Icons.open_in_new),
            label: const Text('Open the card page again'),
          ),
        TextButton(onPressed: _check, child: const Text('Check now')),
        const SizedBox(height: 4),
        Text(
          'You can close this. Once the payment arrives it is applied automatically.',
          textAlign: TextAlign.center,
          style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
        TextButton(onPressed: () => Navigator.of(context).pop(_state), child: const Text('Close')),
      ],
    );
  }

  Widget _done(BuildContext context) {
    final s = _state!;
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final ok = s.isPaid || s.isInReview;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        Icon(ok ? Icons.check_circle_rounded : Icons.cancel_rounded, size: 72, color: ok ? Colors.green : cs.error),
        const SizedBox(height: 12),
        Text(
          s.isPaid || s.isInReview ? _t('Payment received', 'Ubwishyu bwakiriwe') : _t('Payment did not go through', 'Ubwishyu ntibwakunze'),
          textAlign: TextAlign.center,
          style: t.titleLarge?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          s.isPaid
              ? _t('Thank you! ${widget.title} is unlocked.', 'Murakoze! ${widget.title} byafunguwe.')
              : (s.message ?? (s.isInReview ? 'ECH is finishing your order and will unlock it shortly.' : 'You were not charged.')),
          textAlign: TextAlign.center,
          style: t.bodyMedium,
        ),
        const SizedBox(height: 24),
        if (ok)
          FilledButton(
            onPressed: () => Navigator.of(context).pop(s),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            child: Text(_t('Continue', 'Komeza')),
          )
        else ...[
          FilledButton(
            onPressed: () => setState(() {
              _step = _Step.form;
              _error = null;
            }),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            child: Text(_t('Try again', 'Ongera ugerageze')),
          ),
          TextButton(onPressed: () => Navigator.of(context).pop(s), child: const Text('Close')),
        ],
      ],
    );
  }

  Widget _notice(BuildContext context, String text, Color color, IconData icon) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(10)),
        child: Row(children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: TextStyle(color: color))),
        ]),
      );
}
