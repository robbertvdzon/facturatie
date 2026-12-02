import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'api.dart';
import 'browser.dart';
import 'format.dart';

class InvoiceDetailScreen extends StatefulWidget {
  const InvoiceDetailScreen({super.key, required this.id});
  final String id;

  @override
  State<InvoiceDetailScreen> createState() => _InvoiceDetailScreenState();
}

class _InvoiceDetailScreenState extends State<InvoiceDetailScreen> {
  Map<String, dynamic>? view;
  Map<String, dynamic>? settings;
  Object? error;
  var busy = false;

  Map<String, dynamic> get invoice => view!['invoice'] as Map<String, dynamic>;
  Map<String, dynamic> get company => settings!['company'] as Map<String, dynamic>;
  String get _path => '/api/v1/invoices/${widget.id}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => error = null);
    try {
      final results = await Future.wait([api.get(_path), api.get('/api/v1/settings')]);
      if (!mounted) return;
      setState(() {
        view = Map<String, dynamic>.from(results[0] as Map);
        settings = Map<String, dynamic>.from(results[1] as Map);
      });
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _payment(String action, {String? paidDate, String transactionId = ''}) => _run(() async {
    final result = await api.put('$_path/payment', {'action': action, 'date': paidDate, 'transactionId': transactionId});
    setState(() => view = Map<String, dynamic>.from(result as Map));
  });

  Future<void> _markPaid() async {
    final paidDate = await pickDate(context, null);
    if (paidDate != null) await _payment('PAID', paidDate: paidDate);
  }

  Future<void> _delete() async {
    final label = invoice['number'] ?? 'dit concept';
    if (!await confirm(context, 'Factuur verwijderen', 'Weet je zeker dat je factuur $label wilt verwijderen? '
        'Dit kan niet ongedaan worden gemaakt.', action: 'Verwijderen')) {
      return;
    }
    await _run(() async {
      await api.delete(_path);
      if (mounted) context.go('/facturen');
    });
  }

  Future<void> _newFrom(String action) => _run(() async {
    final created = await api.post('$_path/$action') as Map;
    if (mounted) context.go('/facturen/${created['id']}/bewerken');
  });

  Future<void> _send() async {
    final to = TextEditingController(text: '${invoice['customerEmail'] ?? ''}');
    final name = company['name'] as String? ?? '';
    String fill(String template) => template
        .replaceAll('{nummer}', '${invoice['number']}')
        .replaceAll('{bedrag}', money(invoice['totalIncl']))
        .replaceAll('{vervaldatum}', date(invoice['dueDate']))
        .replaceAll('{klant}', '${invoice['customerName']}')
        .replaceAll('{bedrijf}', name);
    final subjectTemplate = (company['mailSubject'] as String? ?? '').trim();
    final bodyTemplate = (company['mailBody'] as String? ?? '').trim();
    final subject = TextEditingController(
        text: fill(subjectTemplate.isEmpty ? 'Factuur {nummer} van {bedrijf}' : subjectTemplate));
    final body = TextEditingController(
        text: fill(bodyTemplate.isEmpty
            ? 'Beste relatie,\n\nIn de bijlage vind je factuur {nummer} van {bedrag}. '
                  'Graag betalen voor {vervaldatum}.\n\nMet vriendelijke groet,\n{bedrijf}'
            : bodyTemplate));
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Factuur ${invoice['number']} versturen'),
        content: SizedBox(
          width: 560,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: to, decoration: const InputDecoration(labelText: 'Aan (e-mailadres)')),
            const SizedBox(height: 12),
            TextField(controller: subject, decoration: const InputDecoration(labelText: 'Onderwerp')),
            const SizedBox(height: 12),
            TextField(controller: body, maxLines: 9, decoration: const InputDecoration(labelText: 'Bericht')),
            const SizedBox(height: 8),
            const Align(
              alignment: Alignment.centerLeft,
              child: Text('De factuur gaat als PDF mee; je krijgt zelf een kopie (bcc).',
                  style: TextStyle(fontSize: 12, color: Color(0xFF6B7480))),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuleren')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Versturen')),
        ],
      ),
    );
    if (ok != true) return;
    await _run(() async {
      final result = await api.post('$_path/send', {'to': to.text, 'subject': subject.text, 'body': body.text});
      setState(() => view = Map<String, dynamic>.from(result as Map));
      if (mounted) showInfo(context, 'Factuur verstuurd naar ${to.text}.');
    });
  }

  @override
  Widget build(BuildContext context) => AppPage(
    title: view == null
        ? 'Factuur'
        : (invoice['definitive'] == true ? 'Factuur ${invoice['number']}' : 'Conceptfactuur'),
    back: () => context.go('/facturen'),
    child: Loader(loading: view == null, error: error, retry: _load, builder: _content),
  );

  Widget _content(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.only(bottom: 28),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(child: Center(child: _paper())),
      const SizedBox(width: 24),
      SizedBox(width: 290, child: _actions()),
    ]),
  );

  /// De factuur zoals hij op papier komt (de PDF heeft dezelfde indeling).
  Widget _paper() {
    final lines = (invoice['lines'] as List).cast<Map<String, dynamic>>();
    const small = TextStyle(fontSize: 12);
    const bold = TextStyle(fontWeight: FontWeight.w700);
    final credit = toNum(invoice['totalIncl']) < 0;
    String joined(List<dynamic> parts) => parts.where((p) => '$p'.trim().isNotEmpty).join(' ');
    Widget totalRow(String label, dynamic amount, {bool strong = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Expanded(child: Text(label, textAlign: TextAlign.right, style: strong ? bold : null)),
        SizedBox(width: 130, child: Text(money(amount), textAlign: TextAlign.right, style: strong ? bold : null)),
      ]),
    );
    return Container(
      width: 780,
      padding: const EdgeInsets.fromLTRB(56, 48, 56, 56),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFF2E4252)),
        boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 8, offset: Offset(2, 3))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text('${company['name']}', style: bold),
          Text('${company['address']}'),
          Text(joined([company['postcode'], company['city']])),
          const SizedBox(height: 14),
          for (final e in {
            'Btw-nummer': company['vatNumber'],
            'KVK-nummer': company['kvkNumber'],
            'Tel.': company['phone'],
            'IBAN': company['iban'],
            'BIC': company['bic'],
          }.entries)
            if ('${e.value}'.isNotEmpty) Text('${e.key}: ${e.value}', style: small),
        ]),
        const SizedBox(height: 8),
        Text('${invoice['customerName']}', style: bold.copyWith(fontSize: 15)),
        if ('${invoice['customerContact']}'.isNotEmpty) Text('T.a.v. ${invoice['customerContact']}'),
        Text('${invoice['customerAddress']}'),
        Text(joined([invoice['customerPostcode'], invoice['customerCity']])),
        if ('${invoice['customerCountry']}'.isNotEmpty) Text('${invoice['customerCountry']}'),
        const SizedBox(height: 70),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: Text('${credit ? 'Creditfactuur' : 'Factuur'}: ${invoice['number'] ?? 'CONCEPT'}',
                style: bold.copyWith(fontSize: 16)),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('Factuurdatum: ${date(invoice['date'])}'),
            Text('Vervaldatum: ${date(invoice['dueDate'])}'),
          ]),
        ]),
        const SizedBox(height: 22),
        const Row(children: [
          SizedBox(width: 80, child: Text('Aantal', style: bold)),
          Expanded(child: Text('Beschrijving', style: bold)),
          SizedBox(width: 130, child: Text('Bedrag\nexcl. btw', textAlign: TextAlign.right, style: bold)),
        ]),
        const Divider(),
        for (final line in lines) ...[
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 80, child: Text(plain(line['quantity']))),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${line['description']}'),
                Text('Stuksprijs: ${money(line['unitPrice'])}',
                    style: const TextStyle(fontSize: 12, color: Color(0xFF6B7480))),
              ]),
            ),
            SizedBox(width: 130, child: Text(money(line['amount']), textAlign: TextAlign.right)),
          ]),
          const Divider(),
        ],
        totalRow('Totaalbedrag excl. btw', invoice['totalExcl']),
        totalRow('Btw', invoice['totalVat']),
        totalRow('Totaalbedrag incl. btw', invoice['totalIncl'], strong: true),
        if ('${invoice['notes']}'.isNotEmpty) ...[const SizedBox(height: 20), Text('${invoice['notes']}')],
      ]),
    );
  }

  Widget _actions() {
    final status = view!['status'] as String;
    final definitive = invoice['definitive'] == true;
    final unsettled = status == 'OPEN' || status == 'OVERDUE' || status == 'LIKELY';
    final candidates = (view!['candidates'] as List).cast<Map<String, dynamic>>();
    final mailConfigured = settings!['mailConfigured'] == true;
    Widget button(IconData icon, String label, VoidCallback? onPressed) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: OutlinedButton.icon(
        onPressed: busy ? null : onPressed,
        icon: Icon(icon, size: 18),
        label: Align(alignment: Alignment.centerLeft, child: Text(label)),
      ),
    );
    const heading = TextStyle(fontSize: 17, fontWeight: FontWeight.w600);
    const hint = TextStyle(fontSize: 12, color: Color(0xFF6B7480));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      button(Icons.picture_as_pdf_outlined, 'Download als PDF', () => _run(() async => saveFile(await api.download('$_path/pdf')))),
      button(Icons.open_in_new, 'Bekijk PDF', () => _run(() async => openFile(await api.download('$_path/pdf')))),
      button(Icons.edit_outlined, 'Bewerk deze factuur', () => context.go('/facturen/${widget.id}/bewerken')),
      button(Icons.copy_outlined, 'Kopieer deze factuur', () => _newFrom('copy')),
      if (definitive && status != 'CREDIT') button(Icons.undo, 'Maak creditfactuur', () => _newFrom('credit')),
      button(Icons.delete_outline, 'Verwijder deze factuur', _delete),
      const SizedBox(height: 12),
      if (definitive) ...[
        const Text('Verzenden', style: heading),
        const SizedBox(height: 4),
        Text(
            invoice['sentAt'] != null
                ? 'Verstuurd op ${date('${invoice['sentAt']}'.substring(0, 10))}.'
                : mailConfigured
                ? 'Verstuur de factuur als PDF per e-mail.'
                : 'Mailen is nog niet ingesteld op de server; download de PDF en verstuur hem zelf.',
            style: hint),
        const SizedBox(height: 8),
        FilledButton(onPressed: busy || !mailConfigured ? null : _send, child: const Text('Verstuur deze factuur')),
        const SizedBox(height: 20),
        const Text('Betaling', style: heading),
        const SizedBox(height: 6),
        Align(alignment: Alignment.centerLeft, child: StatusBadge(view!)),
        const SizedBox(height: 6),
        Text('${view!['statusReason']}', style: hint),
        const SizedBox(height: 8),
        for (final c in candidates)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${date(c['date'])} · ${money(c['amount'])}', style: const TextStyle(fontWeight: FontWeight.w600)),
                Text('${c['counterparty']}', style: const TextStyle(fontSize: 12)),
                Text('${c['description']}', maxLines: 3, overflow: TextOverflow.ellipsis, style: hint),
                Row(children: [
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => _payment('PAID', paidDate: '${c['date']}', transactionId: '${c['transactionId']}'),
                    child: const Text('Dit is de betaling'),
                  ),
                  TextButton(
                    onPressed: busy ? null : () => _payment('REJECT', transactionId: '${c['transactionId']}'),
                    child: const Text('Is het niet'),
                  ),
                ]),
              ]),
            ),
          ),
        if (unsettled) button(Icons.check, 'Markeer als betaald', _markPaid),
        if (status == 'PAID') button(Icons.close, 'Markeer als onbetaald', () => _payment('UNPAID')),
      ],
    ]);
  }
}
