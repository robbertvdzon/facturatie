import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'api.dart';
import 'browser.dart';
import 'format.dart';

/// De melding over te lang openstaande facturen verschijnt één keer per keer dat je de app opent.
final _lateWarningShown = <String>{};

class InvoicesScreen extends StatefulWidget {
  const InvoicesScreen({super.key});

  @override
  State<InvoicesScreen> createState() => _InvoicesScreenState();
}

class _InvoicesScreenState extends State<InvoicesScreen> {
  Map<String, dynamic>? data;
  Object? error;
  var busy = false;
  var filter = 'ALL';
  int? year;
  var search = '';
  final selected = <String>{};

  static const filters = {
    'ALL': 'Alle',
    'CONCEPT': 'Concepten',
    'UNPAID': 'Nog niet betaald',
    'OVERDUE': 'Verlopen',
    'PAID': 'Betaald',
    'CREDIT': 'Creditfacturen',
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => error = null);
    try {
      final result = Map<String, dynamic>.from(await api.get('/api/v1/invoices') as Map);
      if (!mounted) return;
      setState(() => data = result);
      final late = result['late'] as List;
      // Per administratie één keer.
      if (late.isNotEmpty && _lateWarningShown.add(api.administration ?? '')) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _showLate(late));
      }
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  void _showLate(List late) {
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.warning_amber_rounded, color: Color(0xFFE5432D), size: 36),
        title: Text(late.length == 1
            ? 'Eén factuur is al twee maanden onbetaald'
            : '${late.length} facturen zijn al twee maanden of langer onbetaald'),
        content: SizedBox(
          width: 520,
          child: ListView(shrinkWrap: true, children: [
            for (final v in late)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text('${v['invoice']['number']} — ${v['invoice']['customerName']}'),
                subtitle: Text('Factuurdatum ${date(v['invoice']['date'])}'),
                trailing: Text(money(v['invoice']['totalIncl'])),
                onTap: () {
                  Navigator.pop(context);
                  this.context.go('/facturen/${v['invoice']['id']}');
                },
              ),
          ]),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              setState(() {
                filter = 'UNPAID';
                year = null;
              });
            },
            child: const Text('Toon openstaande facturen'),
          ),
          FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Sluiten')),
        ],
      ),
    );
  }

  List<Map<String, dynamic>> get _rows {
    final all = (data!['invoices'] as List).cast<Map<String, dynamic>>();
    final query = search.trim().toLowerCase();
    return all.where((v) {
      final i = v['invoice'] as Map<String, dynamic>;
      final status = v['status'] as String;
      final matchesFilter = switch (filter) {
        'CONCEPT' => status == 'CONCEPT',
        'UNPAID' => status == 'OPEN' || status == 'OVERDUE' || status == 'LIKELY',
        'OVERDUE' => status == 'OVERDUE',
        'PAID' => status == 'PAID',
        'CREDIT' => status == 'CREDIT' || status == 'CREDITED',
        _ => true,
      };
      if (!matchesFilter) return false;
      if (year != null && !'${i['date']}'.startsWith('$year')) return false;
      if (query.isEmpty) return true;
      return '${i['number']} ${i['customerName']} ${i['description']}'.toLowerCase().contains(query);
    }).toList();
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

  Future<void> _zip() => _run(() async {
    saveFile(await api.download('/api/v1/invoices/zip', body: {'ids': selected.toList()}));
  });

  Future<void> _markPaid(bool paid) async {
    String? paidDate;
    if (paid) {
      final choice = await showDialog<String>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text('${selected.length} facturen als betaald markeren'),
          children: [
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, 'due'),
              child: const Text('Betaaldatum onbekend (gebruik de vervaldatum)'),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, 'pick'),
              child: const Text('Kies één betaaldatum voor alle facturen'),
            ),
          ],
        ),
      );
      if (choice == null || !mounted) return;
      if (choice == 'pick') {
        paidDate = await pickDate(context, null);
        if (paidDate == null) return;
      }
    }
    await _run(() async {
      final result = await api.post('/api/v1/invoices/payment-bulk',
          {'ids': selected.toList(), 'action': paid ? 'PAID' : 'UNPAID', 'date': paidDate});
      setState(() {
        data = Map<String, dynamic>.from(result as Map);
        selected.clear();
      });
    });
  }

  @override
  Widget build(BuildContext context) => AppPage(
    title: 'Facturen',
    actions: [
      FilledButton.icon(
        onPressed: () => context.go('/facturen/nieuw'),
        icon: const Icon(Icons.add),
        label: const Text('Nieuwe factuur'),
      ),
    ],
    child: Loader(loading: data == null, error: error, retry: _load, builder: _content),
  );

  Widget _content(BuildContext context) {
    final rows = _rows;
    final years = (data!['years'] as List).cast<int>();
    final allSelected = rows.isNotEmpty && rows.every((v) => selected.contains(v['invoice']['id']));
    final warning = data!['bankWarning'] as String?;
    final unpaid = rows.where((v) => const {'OPEN', 'OVERDUE', 'LIKELY'}.contains(v['status'])).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: 12, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
        DropdownButton<String>(
          value: filter,
          underline: const SizedBox.shrink(),
          items: [for (final e in filters.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
          onChanged: (v) => setState(() => filter = v!),
        ),
        DropdownButton<int?>(
          value: year,
          underline: const SizedBox.shrink(),
          items: [
            const DropdownMenuItem(value: null, child: Text('Alle jaren')),
            for (final y in years) DropdownMenuItem(value: y, child: Text('Jan - dec $y')),
          ],
          onChanged: (v) => setState(() => year = v),
        ),
        SizedBox(
          width: 280,
          child: TextField(
            decoration: const InputDecoration(hintText: 'Zoeken', prefixIcon: Icon(Icons.search, size: 20)),
            onChanged: (v) => setState(() => search = v),
          ),
        ),
        if (selected.isNotEmpty) ...[
          OutlinedButton.icon(
            onPressed: busy ? null : _zip,
            icon: const Icon(Icons.folder_zip_outlined, size: 18),
            label: Text('Download als zip (${selected.length})'),
          ),
          OutlinedButton(onPressed: busy ? null : () => _markPaid(true), child: const Text('Markeer als betaald')),
          OutlinedButton(onPressed: busy ? null : () => _markPaid(false), child: const Text('Markeer als onbetaald')),
        ],
      ]),
      if (warning != null)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Row(children: [
            const Icon(Icons.info_outline, size: 18, color: Color(0xFFE08A00)),
            const SizedBox(width: 8),
            Expanded(child: Text(warning, style: const TextStyle(color: Color(0xFF6B7480)))),
          ]),
        ),
      const SizedBox(height: 12),
      Expanded(
        child: Card(
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 20, 6),
              child: Row(children: [
                Checkbox(
                  value: allSelected,
                  onChanged: (v) => setState(() {
                    final ids = rows.map((r) => r['invoice']['id'] as String);
                    v == true ? selected.addAll(ids) : selected.removeAll(ids.toList());
                  }),
                ),
                const SizedBox(width: 110, child: _Head('Datum')),
                const SizedBox(width: 210, child: _Head('Contact')),
                const Expanded(child: _Head('Omschrijving')),
                const _Head('Bedrag'),
              ]),
            ),
            const Divider(height: 1),
            Expanded(
              child: rows.isEmpty
                  ? const Center(child: Text('Geen facturen gevonden.'))
                  : ListView.separated(
                      itemCount: rows.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) => _row(rows[index]),
                    ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              child: Row(children: [
                Text('${rows.length} facturen'),
                const SizedBox(width: 24),
                // Wat van de getoonde facturen nog niet betaald is.
                Text(
                  unpaid.isEmpty
                      ? 'Alles betaald'
                      : '${unpaid.length} nog niet betaald · ${money(unpaid.fold<num>(0, (s, v) => s + toNum(v['invoice']['totalIncl'])))} incl. btw',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: unpaid.isEmpty ? statusColor('PAID') : statusColor('OVERDUE'),
                  ),
                ),
                const Spacer(),
                Text('Totaal excl. btw ${money(rows.fold<num>(0, (s, v) => s + toNum(v['invoice']['totalExcl'])))}'
                    '   ·   incl. btw ${money(rows.fold<num>(0, (s, v) => s + toNum(v['invoice']['totalIncl'])))}',
                    style: const TextStyle(fontWeight: FontWeight.w600)),
              ]),
            ),
          ]),
        ),
      ),
      const SizedBox(height: 16),
    ]);
  }

  Widget _row(Map<String, dynamic> view) {
    final i = view['invoice'] as Map<String, dynamic>;
    final id = i['id'] as String;
    return InkWell(
      onTap: () => context.go('/facturen/$id'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 10, 20, 10),
        child: Row(children: [
          Checkbox(
            value: selected.contains(id),
            onChanged: (v) => setState(() => v == true ? selected.add(id) : selected.remove(id)),
          ),
          SizedBox(
            width: 110,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(date(i['date']), style: const TextStyle(fontSize: 12)),
              Text('${i['number'] ?? 'concept'}', style: const TextStyle(fontSize: 12)),
            ]),
          ),
          SizedBox(
            width: 210,
            child: Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Text('${i['customerName']}', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
            ),
          ),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${i['description']}',
                  overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              StatusBadge(view),
            ]),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(money(i['totalExcl']), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            Text('${money(i['totalIncl'])} incl. btw', style: const TextStyle(fontSize: 11, color: Color(0xFF6B7480))),
          ]),
        ]),
      ),
    );
  }
}

class _Head extends StatelessWidget {
  const _Head(this.text);
  final String text;
  @override
  Widget build(BuildContext context) =>
      Text(text, style: const TextStyle(color: Color(0xFF8A949E), fontWeight: FontWeight.w600));
}
