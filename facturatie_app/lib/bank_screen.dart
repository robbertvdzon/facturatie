import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'api.dart';
import 'format.dart';

/// De rekening waarop de facturen betaald worden, met alle bekende bijschrijvingen en per
/// bijschrijving de factuur of facturen die ermee betaald zijn.
class BankScreen extends StatefulWidget {
  const BankScreen({super.key, this.transactionId});

  /// Als deze gezet is (vanuit een factuur) staat alleen die bijschrijving in beeld.
  final String? transactionId;

  @override
  State<BankScreen> createState() => _BankScreenState();
}

class _BankScreenState extends State<BankScreen> {
  Map<String, dynamic>? data;
  Object? error;
  var filter = 'ALL';
  var search = '';

  static const filters = {
    'ALL': 'Alle bijschrijvingen',
    'LINKED': 'Bij een factuur',
    'UNLINKED': 'Zonder factuur',
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => error = null);
    try {
      final result = await api.get('/api/v1/bank');
      if (mounted) setState(() => data = Map<String, dynamic>.from(result as Map));
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  /// NL88ABNA0532750330 → NL88 ABNA 0532 7503 30
  static String _iban(String iban) =>
      iban.replaceAllMapped(RegExp(r'.{1,4}'), (m) => '${m.group(0)} ').trim();

  @override
  Widget build(BuildContext context) => AppPage(
    title: 'Bank',
    actions: [
      OutlinedButton.icon(
        onPressed: _load,
        icon: const Icon(Icons.refresh, size: 18),
        label: const Text('Vernieuwen'),
      ),
    ],
    child: Loader(loading: data == null, error: error, retry: _load, builder: _content),
  );

  Widget _content(BuildContext context) {
    const hint = TextStyle(color: Color(0xFF6B7480));
    final warning = data!['warning'] as String?;
    final iban = '${data!['iban']}';
    final name = '${data!['accountName']}';
    final all = (data!['credits'] as List).cast<Map<String, dynamic>>();
    final query = search.trim().toLowerCase();
    final single = widget.transactionId;
    final rows = all.where((c) {
      if (single != null) return c['transactionId'] == single;
      final linked = (c['invoices'] as List).isNotEmpty;
      if (filter == 'LINKED' && !linked) return false;
      if (filter == 'UNLINKED' && linked) return false;
      if (query.isEmpty) return true;
      final numbers = (c['invoices'] as List).map((i) => '${i['number']}').join(' ');
      return '${c['counterparty']} ${c['description']} $numbers'.toLowerCase().contains(query);
    }).toList();
    final linkedCount = all.where((c) => (c['invoices'] as List).isNotEmpty).length;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            const Icon(Icons.account_balance_outlined, size: 32, color: Color(0xFF2E4252)),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(iban.isEmpty ? 'Nog geen rekening gekozen' : _iban(iban),
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                if (name.isNotEmpty) Text(name),
                const SizedBox(height: 4),
                Text(
                    all.isEmpty
                        ? 'Op deze rekening komen je facturen binnen.'
                        : 'Op deze rekening komen je facturen binnen. ${all.length} bijschrijvingen bekend vanaf '
                              '${date(data!['from'])}, waarvan $linkedCount bij een factuur horen.',
                    style: hint),
              ]),
            ),
            OutlinedButton(onPressed: () => context.go('/instellingen'), child: const Text('Andere rekening kiezen')),
          ]),
        ),
      ),
      if (warning != null)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Row(children: [
            const Icon(Icons.info_outline, size: 18, color: Color(0xFFE08A00)),
            const SizedBox(width: 8),
            Expanded(child: Text(warning, style: hint)),
          ]),
        ),
      const SizedBox(height: 12),
      if (single != null)
        Align(
          alignment: Alignment.centerLeft,
          child: InputChip(
            label: const Text('Alleen de bijschrijving van deze factuur'),
            onDeleted: () => context.go('/bank'),
            deleteButtonTooltipMessage: 'Toon alle bijschrijvingen',
          ),
        )
      else
        Wrap(spacing: 12, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
          DropdownButton<String>(
            value: filter,
            underline: const SizedBox.shrink(),
            items: [for (final e in filters.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) => setState(() => filter = v!),
          ),
          SizedBox(
            width: 280,
            child: TextField(
              decoration: const InputDecoration(hintText: 'Zoeken', prefixIcon: Icon(Icons.search, size: 20)),
              onChanged: (v) => setState(() => search = v),
            ),
          ),
        ]),
      const SizedBox(height: 12),
      Expanded(
        child: Card(
          child: rows.isEmpty
              ? Center(
                  child: Text(single != null
                      ? 'Deze bijschrijving is bij de bank niet meer bekend.'
                      : 'Geen bijschrijvingen gevonden.'),
                )
              : ListView.separated(
                  itemCount: rows.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) => _row(rows[index]),
                ),
        ),
      ),
      const SizedBox(height: 16),
    ]);
  }

  Widget _row(Map<String, dynamic> credit) {
    final invoices = (credit['invoices'] as List).cast<Map<String, dynamic>>();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 100, child: Text(date(credit['date']))),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${credit['counterparty']}', style: const TextStyle(fontWeight: FontWeight.w600)),
            Text('${credit['description']}',
                // Eén bijschrijving (geopend vanuit een factuur) tonen we volledig.
                maxLines: widget.transactionId == null ? 2 : null,
                overflow: widget.transactionId == null ? TextOverflow.ellipsis : null,
                style: const TextStyle(fontSize: 12, color: Color(0xFF6B7480))),
            if (invoices.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Wrap(spacing: 8, runSpacing: 6, children: [
                  for (final invoice in invoices)
                    ActionChip(
                      avatar: const Icon(Icons.description_outlined, size: 16),
                      label: Text('Factuur ${invoice['number']} · ${money(invoice['totalIncl'])}'),
                      tooltip: 'Open factuur ${invoice['number']} van ${invoice['customerName']}',
                      onPressed: () => context.go('/facturen/${invoice['id']}'),
                    ),
                ]),
              ),
          ]),
        ),
        const SizedBox(width: 16),
        Text(money(credit['amount']), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      ]),
    );
  }
}
