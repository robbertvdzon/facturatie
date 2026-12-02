import 'dart:typed_data';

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
  Uint8List? background;
  Object? error;
  var busy = false;

  Map<String, dynamic> get invoice => view!['invoice'] as Map<String, dynamic>;
  Map<String, dynamic> get company =>
      settings!['company'] as Map<String, dynamic>;
  String get _path => '/api/v1/invoices/${widget.id}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => error = null);
    try {
      final results = await Future.wait([
        api.get(_path),
        api.get('/api/v1/settings'),
      ]);
      if (!mounted) return;
      setState(() {
        view = Map<String, dynamic>.from(results[0] as Map);
        settings = Map<String, dynamic>.from(results[1] as Map);
      });
      // Het briefpapier voor het voorbeeld; zonder briefpapier blijft het papier wit.
      if (settings!['hasBackground'] == true && background == null) {
        final image = await api.download('/api/v1/settings/background');
        if (mounted) setState(() => background = image.bytes);
      }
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

  Future<void> _payment(
    String action, {
    String? paidDate,
    String transactionId = '',
  }) => _run(() async {
    final result = await api.put('$_path/payment', {
      'action': action,
      'date': paidDate,
      'transactionId': transactionId,
    });
    setState(() => view = Map<String, dynamic>.from(result as Map));
  });

  Future<void> _finalize() => _run(() async {
    await api.post('$_path/finalize');
    await _load();
  });

  Future<void> _markPaid() async {
    final paidDate = await pickDate(context, null);
    if (paidDate != null) await _payment('PAID', paidDate: paidDate);
  }

  Future<void> _delete() async {
    final label = invoice['number'] ?? 'dit concept';
    if (!await confirm(
      context,
      'Factuur verwijderen',
      'Weet je zeker dat je factuur $label wilt verwijderen? '
          'Dit kan niet ongedaan worden gemaakt.',
      action: 'Verwijderen',
    )) {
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

  @override
  Widget build(BuildContext context) => AppPage(
    title: view == null
        ? 'Factuur'
        : (invoice['definitive'] == true
              ? 'Factuur ${invoice['number']}'
              : 'Conceptfactuur'),
    back: () => context.go('/facturen'),
    child: Loader(
      loading: view == null,
      error: error,
      retry: _load,
      builder: _content,
    ),
  );

  Widget _content(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.only(bottom: 28),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            children: [
              // Een concept maak je hier definitief; pas dan krijgt de factuur een nummer.
              if (invoice['definitive'] != true)
                Container(
                  width: 780,
                  margin: const EdgeInsets.only(bottom: 16),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFFDDE5EC),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.lightbulb_outline),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text(
                          'Dit is een concept. Controleer de factuur en maak hem daarna definitief.',
                          style: TextStyle(fontSize: 16),
                        ),
                      ),
                      FilledButton(
                        onPressed: busy ? null : _finalize,
                        child: const Text('Maak deze factuur definitief'),
                      ),
                    ],
                  ),
                ),
              _paper(),
            ],
          ),
        ),
        const SizedBox(width: 24),
        SizedBox(width: 290, child: _actions()),
      ],
    ),
  );

  /// De factuur zoals hij op papier komt (de PDF heeft dezelfde indeling).
  Widget _paper() {
    final lines = (invoice['lines'] as List).cast<Map<String, dynamic>>();
    const small = TextStyle(fontSize: 12);
    const bold = TextStyle(fontWeight: FontWeight.w600);
    final credit = toNum(invoice['totalIncl']) < 0;
    String joined(List<dynamic> parts) =>
        parts.where((p) => '$p'.trim().isNotEmpty).join(' ');
    Widget totalRow(String label, dynamic amount, {bool strong = false}) =>
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  textAlign: TextAlign.right,
                  style: strong ? bold : null,
                ),
              ),
              SizedBox(
                width: 130,
                child: Text(
                  money(amount),
                  textAlign: TextAlign.right,
                  style: strong ? bold : null,
                ),
              ),
            ],
          ),
        );
    // Een staande A4 (210 x 297); een lange factuur mag langer worden dan één pagina.
    const width = 780.0;
    const pageHeight = width * 297 / 210;
    return Container(
      width: width,
      constraints: const BoxConstraints(minHeight: pageHeight),
      // Met briefpapier blijft de tekst boven het beeld onderaan, net als in de PDF.
      padding: EdgeInsets.fromLTRB(
        56,
        48,
        56,
        background == null ? 56 : pageHeight * 150 / 842,
      ),
      decoration: BoxDecoration(
        color: Colors.white,
        image: background == null
            ? null
            : DecorationImage(
                image: MemoryImage(background!),
                fit: BoxFit.fitWidth,
                alignment: Alignment.topCenter,
              ),
        border: Border.all(color: const Color(0xFF2E4252)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x22000000),
            blurRadius: 8,
            offset: Offset(2, 3),
          ),
        ],
      ),
      // Zelfde lettertype als de PDF.
      child: DefaultTextStyle.merge(
        style: const TextStyle(
          fontFamily: 'Kanit',
          color: Colors.black,
          fontSize: 13.5,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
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
                  if ('${e.value}'.isNotEmpty)
                    Text('${e.key}: ${e.value}', style: small),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '${invoice['customerName']}',
              style: bold.copyWith(fontSize: 15),
            ),
            if ('${invoice['customerContact']}'.isNotEmpty)
              Text('T.a.v. ${invoice['customerContact']}'),
            Text('${invoice['customerAddress']}'),
            Text(
              joined([invoice['customerPostcode'], invoice['customerCity']]),
            ),
            if ('${invoice['customerCountry']}'.isNotEmpty)
              Text('${invoice['customerCountry']}'),
            const SizedBox(height: 70),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Text(
                    '${credit ? 'Creditfactuur' : 'Factuur'}: ${invoice['number'] ?? 'CONCEPT'}',
                    style: bold.copyWith(fontSize: 16),
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('Factuurdatum: ${date(invoice['date'])}'),
                    Text('Vervaldatum: ${date(invoice['dueDate'])}'),
                  ],
                ),
              ],
            ),
            if ('${invoice['introduction'] ?? ''}'.isNotEmpty) ...[
              const SizedBox(height: 18),
              Text('${invoice['introduction']}'),
            ],
            const SizedBox(height: 22),
            const Row(
              children: [
                SizedBox(width: 80, child: Text('Aantal', style: bold)),
                Expanded(child: Text('Beschrijving', style: bold)),
                SizedBox(
                  width: 130,
                  child: Text(
                    'Bedrag\nexcl. btw',
                    textAlign: TextAlign.right,
                    style: bold,
                  ),
                ),
              ],
            ),
            const Divider(),
            for (final line in lines) ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 80, child: Text(quantity(line['quantity']))),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${line['description']}'),
                        if (company['showUnitPrice'] != false)
                          Text('Stuksprijs: ${money(line['unitPrice'])}'),
                      ],
                    ),
                  ),
                  SizedBox(
                    width: 130,
                    child: Text(
                      money(line['amount']),
                      textAlign: TextAlign.right,
                    ),
                  ),
                ],
              ),
              const Divider(),
            ],
            totalRow('Totaalbedrag excl. btw', invoice['totalExcl']),
            totalRow('Btw', invoice['totalVat']),
            totalRow(
              'Totaalbedrag incl. btw',
              invoice['totalIncl'],
              strong: true,
            ),
            if ('${view!['paymentText'] ?? ''}'.isNotEmpty) ...[
              const SizedBox(height: 28),
              Text('${view!['paymentText']}'),
            ],
            if ('${invoice['notes']}'.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text('${invoice['notes']}'),
            ],
          ],
        ),
      ),
    );
  }

  Widget _actions() {
    final status = view!['status'] as String;
    final definitive = invoice['definitive'] == true;
    final unsettled =
        status == 'OPEN' || status == 'OVERDUE' || status == 'LIKELY';
    final candidates = (view!['candidates'] as List)
        .cast<Map<String, dynamic>>();
    final payments = (view!['payments'] as List? ?? [])
        .cast<Map<String, dynamic>>();
    Widget button(IconData icon, String label, VoidCallback? onPressed) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: OutlinedButton.icon(
            onPressed: busy ? null : onPressed,
            icon: Icon(icon, size: 18),
            label: Align(alignment: Alignment.centerLeft, child: Text(label)),
          ),
        );
    const heading = TextStyle(fontSize: 17, fontWeight: FontWeight.w600);
    const hint = TextStyle(fontSize: 12, color: Color(0xFF6B7480));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        button(
          Icons.picture_as_pdf_outlined,
          'Download als PDF',
          () => _run(() async => saveFile(await api.download('$_path/pdf'))),
        ),
        button(
          Icons.open_in_new,
          'Bekijk PDF',
          () => _run(() async => openFile(await api.download('$_path/pdf'))),
        ),
        button(
          Icons.edit_outlined,
          'Bewerk deze factuur',
          () => context.go('/facturen/${widget.id}/bewerken'),
        ),
        button(
          Icons.copy_outlined,
          'Kopieer deze factuur',
          () => _newFrom('copy'),
        ),
        if (definitive && status != 'CREDIT')
          button(Icons.undo, 'Maak creditfactuur', () => _newFrom('credit')),
        button(Icons.delete_outline, 'Verwijder deze factuur', _delete),
        const SizedBox(height: 12),
        if (definitive) ...[
          const Text('Betaling', style: heading),
          const SizedBox(height: 6),
          Align(alignment: Alignment.centerLeft, child: StatusBadge(view!)),
          const SizedBox(height: 6),
          Text('${view!['statusReason']}', style: hint),
          const SizedBox(height: 8),
          // De bijschrijving(en) waarmee deze factuur betaald is.
          for (final p in payments)
            Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Betaald met deze bijschrijving', style: hint),
                    const SizedBox(height: 4),
                    Text(
                      '${date(p['date'])} · ${money(p['amount'])}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      '${p['counterparty']}',
                      style: const TextStyle(fontSize: 12),
                    ),
                    Text(
                      '${p['description']}',
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: hint,
                    ),
                    TextButton.icon(
                      onPressed: () =>
                          context.go('/bank?tx=${p['transactionId']}'),
                      icon: const Icon(
                        Icons.account_balance_outlined,
                        size: 16,
                      ),
                      label: const Text('Bekijk bij de bank'),
                    ),
                  ],
                ),
              ),
            ),
          if (status == 'PAID' && payments.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                '${invoice['paidTransactionId']}'.isEmpty
                    ? 'Er is geen bijschrijving aan deze factuur gekoppeld.'
                    : 'De bijschrijving van deze betaling is bij de bank niet meer bekend.',
                style: hint,
              ),
            ),
          for (final c in candidates)
            Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${date(c['date'])} · ${money(c['amount'])}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      '${c['counterparty']}',
                      style: const TextStyle(fontSize: 12),
                    ),
                    Text(
                      '${c['description']}',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: hint,
                    ),
                    Row(
                      children: [
                        TextButton(
                          onPressed: busy
                              ? null
                              : () => _payment(
                                  'PAID',
                                  paidDate: '${c['date']}',
                                  transactionId: '${c['transactionId']}',
                                ),
                          child: const Text('Dit is de betaling'),
                        ),
                        TextButton(
                          onPressed: busy
                              ? null
                              : () => _payment(
                                  'REJECT',
                                  transactionId: '${c['transactionId']}',
                                ),
                          child: const Text('Is het niet'),
                        ),
                      ],
                    ),
                    TextButton.icon(
                      onPressed: () => context.go('/bank?tx=${c['transactionId']}'),
                      icon: const Icon(Icons.account_balance_outlined, size: 16),
                      label: const Text('Bekijk bij de bank'),
                    ),
                  ],
                ),
              ),
            ),
          if (unsettled) button(Icons.check, 'Markeer als betaald', _markPaid),
          if (status == 'PAID')
            button(
              Icons.close,
              'Markeer als onbetaald',
              () => _payment('UNPAID'),
            ),
        ],
      ],
    );
  }
}
