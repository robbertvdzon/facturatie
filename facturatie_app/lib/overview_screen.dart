import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'api.dart';
import 'browser.dart';
import 'format.dart';

/// Jaaroverzicht: omzet en btw per jaar, kwartaal, maand en klant, plus wat er nog openstaat.
class OverviewScreen extends StatefulWidget {
  const OverviewScreen({super.key});

  @override
  State<OverviewScreen> createState() => _OverviewScreenState();
}

class _OverviewScreenState extends State<OverviewScreen> {
  Map<String, dynamic>? data;
  Object? error;
  var busy = false;

  @override
  void initState() {
    super.initState();
    _load(null);
  }

  Future<void> _load(int? year) async {
    setState(() => error = null);
    try {
      final result = await api.get('/api/v1/invoices/overview${year == null ? '' : '?year=$year'}');
      if (mounted) setState(() => data = Map<String, dynamic>.from(result as Map));
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  Future<void> _download(Future<DownloadedFile> Function() fetch) async {
    setState(() => busy = true);
    try {
      saveFile(await fetch());
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final year = data?['year'] as int?;
    final invoices = (data?['invoices'] as List? ?? []).cast<Map<String, dynamic>>();
    return AppPage(
      title: 'Jaaroverzicht',
      actions: data == null
          ? const []
          : [
              DropdownButton<int>(
                value: year,
                underline: const SizedBox.shrink(),
                items: [for (final y in (data!['years'] as List).cast<int>()) DropdownMenuItem(value: y, child: Text('$y'))],
                onChanged: (y) => _load(y),
              ),
              OutlinedButton.icon(
                onPressed: busy ? null : () => _download(() => api.download('/api/v1/invoices/overview.csv?year=$year')),
                icon: const Icon(Icons.table_view_outlined, size: 18),
                label: const Text('Download als CSV (Excel)'),
              ),
              OutlinedButton.icon(
                onPressed: busy || invoices.isEmpty
                    ? null
                    : () => _download(() => api.download('/api/v1/invoices/zip',
                          body: {'ids': [for (final v in invoices) v['invoice']['id']]})),
                icon: const Icon(Icons.folder_zip_outlined, size: 18),
                label: Text('Alle facturen van $year als zip'),
              ),
            ],
      child: Loader(loading: data == null, error: error, retry: () => _load(year), builder: _content),
    );
  }

  Widget _content(BuildContext context) {
    final invoices = (data!['invoices'] as List).cast<Map<String, dynamic>>();
    Widget tile(String label, Map totals, {bool incl = false, Color? color}) => Expanded(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(color: Color(0xFF6B7480))),
            const SizedBox(height: 6),
            Text(money(incl ? totals['incl'] : totals['excl']),
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: color)),
            Text('${totals['count']} facturen · ${incl ? 'incl.' : 'excl.'} btw',
                style: const TextStyle(fontSize: 12, color: Color(0xFF6B7480))),
          ]),
        ),
      ),
    );
    Widget table(String title, String first, List rows, String key) => Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          _TotalsRow(first, 'Aantal', 'Excl. btw', 'Btw', 'Incl. btw', header: true),
          for (final r in rows)
            if (key == 'customer' || (r['totals']['count'] as int) > 0 || key == 'label')
              _TotalsRow('${r[key]}', '${r['totals']['count']}', money(r['totals']['excl']), money(r['totals']['vat']),
                  money(r['totals']['incl'])),
          const Divider(height: 12),
          _TotalsRow('Totaal', '${data!['total']['count']}', money(data!['total']['excl']), money(data!['total']['vat']),
              money(data!['total']['incl']), header: true),
        ]),
      ),
    );
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 28),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          tile('Omzet', data!['total']),
          const SizedBox(width: 12),
          tile('Btw-bedrag', {'excl': data!['total']['vat'], 'count': data!['total']['count']}),
          const SizedBox(width: 12),
          tile('Betaald', data!['paid'], incl: true, color: statusColor('PAID')),
          const SizedBox(width: 12),
          tile('Nog niet betaald', data!['open'], incl: true,
              color: (data!['open']['count'] as int) > 0 ? statusColor('OVERDUE') : null),
        ]),
        const SizedBox(height: 16),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: table('Per kwartaal (voor de btw-aangifte)', 'Kwartaal', data!['quarters'] as List, 'label')),
          const SizedBox(width: 16),
          Expanded(child: table('Per klant', 'Klant', data!['customers'] as List, 'customer')),
        ]),
        const SizedBox(height: 16),
        table('Per maand', 'Maand', data!['months'] as List, 'label'),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('Facturen en betalingen', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              if (invoices.isEmpty) const Text('Geen facturen in dit jaar.'),
              for (final v in invoices)
                InkWell(
                  onTap: () => context.go('/facturen/${v['invoice']['id']}'),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(children: [
                      SizedBox(width: 100, child: Text('${v['invoice']['number']}')),
                      SizedBox(width: 95, child: Text(date(v['invoice']['date']))),
                      Expanded(child: Text('${v['invoice']['customerName']}', overflow: TextOverflow.ellipsis)),
                      SizedBox(width: 200, child: Align(alignment: Alignment.centerLeft, child: StatusBadge(v))),
                      SizedBox(width: 120, child: Text(money(v['invoice']['totalExcl']), textAlign: TextAlign.right)),
                      SizedBox(width: 120, child: Text(money(v['invoice']['totalIncl']), textAlign: TextAlign.right)),
                    ]),
                  ),
                ),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _TotalsRow extends StatelessWidget {
  const _TotalsRow(this.a, this.b, this.c, this.d, this.e, {this.header = false});
  final String a, b, c, d, e;
  final bool header;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontWeight: header ? FontWeight.w600 : null);
    Widget right(String text, double width) =>
        SizedBox(width: width, child: Text(text, textAlign: TextAlign.right, style: style));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Expanded(child: Text(a, overflow: TextOverflow.ellipsis, style: style)),
        right(b, 60),
        right(c, 115),
        right(d, 105),
        right(e, 115),
      ]),
    );
  }
}
