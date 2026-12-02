import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'api.dart';
import 'format.dart';

class _Line {
  _Line({String quantity = '1', String description = '', String price = '', String vat = '21'})
    : quantity = TextEditingController(text: quantity),
      description = TextEditingController(text: description),
      price = TextEditingController(text: price),
      vat = TextEditingController(text: vat);
  final TextEditingController quantity, description, price, vat;

  double get amount => ((parseNumber(quantity.text) ?? 0) * (parseNumber(price.text) ?? 0) * 100).roundToDouble() / 100;
  double get vatRate => parseNumber(vat.text) ?? 0;
  Map<String, dynamic> toJson() => {
    'quantity': parseNumber(quantity.text) ?? 0,
    'description': description.text.trim(),
    'unitPrice': parseNumber(price.text) ?? 0,
    'vatRate': vatRate,
  };
}

/// Nieuwe factuur of een bestaande bewerken.
class InvoiceEditScreen extends StatefulWidget {
  const InvoiceEditScreen({super.key, this.id});
  final String? id;

  @override
  State<InvoiceEditScreen> createState() => _InvoiceEditScreenState();
}

class _InvoiceEditScreenState extends State<InvoiceEditScreen> {
  var loading = true;
  Object? error;
  var busy = false;
  List<Map<String, dynamic>> contacts = [];
  String? contactId;
  String? creditFor;
  var wasDefinitive = false;
  String invoiceDate = isoDate(DateTime.now());
  String dueDate = '';
  var termDays = 30;
  String nextNumber = '';
  final number = TextEditingController();
  final description = TextEditingController();
  final notes = TextEditingController();
  final customer = {
    for (final key in ['Name', 'Contact', 'Address', 'Postcode', 'City', 'Country', 'Email'])
      key: TextEditingController(),
  };
  var lines = <_Line>[_Line()];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => error = null);
    try {
      final results = await Future.wait([
        api.get('/api/v1/contacts'),
        api.get('/api/v1/settings'),
        if (widget.id != null) api.get('/api/v1/invoices/${widget.id}'),
      ]);
      contacts = ((results[0] as Map)['contacts'] as List).cast<Map<String, dynamic>>();
      termDays = ((results[1] as Map)['company'] as Map)['paymentTermDays'] as int;
      if (widget.id != null) {
        final i = (results[2] as Map)['invoice'] as Map<String, dynamic>;
        contactId = contacts.any((c) => c['id'] == i['contactId']) ? i['contactId'] as String? : null;
        creditFor = i['creditFor'] as String?;
        wasDefinitive = i['definitive'] == true;
        invoiceDate = '${i['date']}';
        dueDate = '${i['dueDate']}';
        number.text = '${i['number'] ?? ''}';
        description.text = '${i['description']}';
        notes.text = '${i['notes']}';
        for (final e in customer.entries) {
          e.value.text = '${i['customer${e.key}'] ?? ''}';
        }
        lines = [
          for (final l in (i['lines'] as List))
            _Line(
              quantity: plain(l['quantity']),
              description: '${l['description']}',
              price: toNum(l['unitPrice']).toStringAsFixed(2).replaceAll('.', ','),
              vat: plain(l['vatRate']),
            ),
        ];
        if (lines.isEmpty) lines = [_Line()];
      } else {
        dueDate = isoDate(DateTime.now().add(Duration(days: termDays)));
      }
      await _loadNextNumber();
      if (mounted) setState(() => loading = false);
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  Future<void> _loadNextNumber() async {
    final result = await api.get('/api/v1/invoices/next-number?date=$invoiceDate') as Map;
    nextNumber = '${result['number']}';
  }

  void _selectContact(String? id) {
    setState(() => contactId = id);
    final c = contacts.where((c) => c['id'] == id).firstOrNull;
    if (c == null) return;
    customer['Name']!.text = '${c['companyName']}'.isEmpty ? '${c['contactName']}' : '${c['companyName']}';
    customer['Contact']!.text = '${c['companyName']}'.isEmpty ? '' : '${c['contactName']}';
    customer['Address']!.text = '${c['address']}';
    customer['Postcode']!.text = '${c['postcode']}';
    customer['City']!.text = '${c['city']}';
    customer['Country']!.text = '${c['country']}';
    customer['Email']!.text = '${c['email']}';
  }

  Future<void> _pickDate(bool due) async {
    final picked = await pickDate(context, due ? dueDate : invoiceDate);
    if (picked == null) return;
    if (due) {
      setState(() => dueDate = picked);
    } else {
      // De vervaldatum schuift mee met de betaaltermijn.
      final next = isoDate(DateTime.parse(picked).add(Duration(days: termDays)));
      invoiceDate = picked;
      dueDate = next;
      await _loadNextNumber().catchError((_) {});
      if (mounted) setState(() {});
    }
  }

  Future<void> _save(bool definitive) async {
    setState(() => busy = true);
    try {
      final body = {
        'definitive': definitive,
        'number': number.text.trim().isEmpty ? null : number.text.trim(),
        'date': invoiceDate,
        'dueDate': dueDate,
        'contactId': contactId,
        for (final e in customer.entries) 'customer${e.key}': e.value.text,
        'description': description.text,
        'notes': notes.text,
        'creditFor': creditFor,
        'lines': [for (final l in lines) l.toJson()],
      };
      final saved =
          (widget.id == null
                  ? await api.post('/api/v1/invoices', body)
                  : await api.put('/api/v1/invoices/${widget.id}', body))
              as Map;
      if (mounted) context.go('/facturen/${saved['id']}');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AppPage(
    title: widget.id == null ? 'Nieuwe factuur' : 'Factuur bewerken',
    back: () => context.go(widget.id == null ? '/facturen' : '/facturen/${widget.id}'),
    actions: loading
        ? const []
        : [
            if (!wasDefinitive)
              OutlinedButton(onPressed: busy ? null : () => _save(false), child: const Text('Opslaan als concept')),
            FilledButton(
              onPressed: busy ? null : () => _save(true),
              child: Text(wasDefinitive ? 'Opslaan' : 'Maak definitief'),
            ),
          ],
    child: Loader(loading: loading, error: error, retry: _load, builder: _form),
  );

  Widget _field(TextEditingController controller, String label, {int flex = 1, int maxLines = 1, String? hint}) => Expanded(
    flex: flex,
    child: TextField(
      controller: controller,
      maxLines: maxLines,
      decoration: InputDecoration(labelText: label, hintText: hint, floatingLabelBehavior: FloatingLabelBehavior.always),
      onChanged: (_) => setState(() {}),
    ),
  );

  Widget _dateField(String label, String value, VoidCallback onTap) => Expanded(
    child: InkWell(
      onTap: onTap,
      child: InputDecorator(
        decoration: InputDecoration(labelText: label, suffixIcon: const Icon(Icons.calendar_today, size: 18)),
        child: Text(date(value)),
      ),
    ),
  );

  Widget _form(BuildContext context) {
    const gap = SizedBox(width: 12, height: 12);
    final excl = lines.fold<double>(0, (s, l) => s + l.amount);
    final vatByRate = <double, double>{};
    for (final l in lines) {
      vatByRate[l.vatRate] = (vatByRate[l.vatRate] ?? 0) + l.amount;
    }
    final vat = vatByRate.entries.fold<double>(0, (s, e) => s + (e.key * e.value).roundToDouble() / 100);
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 28),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 980),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    flex: 3,
                    child: Column(children: [
                      DropdownButtonFormField<String?>(
                        initialValue: contactId,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Klant (uit contacten)'),
                        items: [
                          const DropdownMenuItem(value: null, child: Text('— vul hieronder zelf in —')),
                          for (final c in contacts)
                            DropdownMenuItem(
                              value: c['id'] as String,
                              child: Text('${c['companyName']}'.isEmpty ? '${c['contactName']}' : '${c['companyName']}'),
                            ),
                        ],
                        onChanged: _selectContact,
                      ),
                      gap,
                      Row(children: [_field(customer['Name']!, 'Naam klant')]),
                      gap,
                      Row(children: [_field(customer['Contact']!, 'T.a.v.')]),
                      gap,
                      Row(children: [_field(customer['Address']!, 'Adres')]),
                      gap,
                      Row(children: [
                        _field(customer['Postcode']!, 'Postcode'),
                        gap,
                        _field(customer['City']!, 'Plaats', flex: 2),
                      ]),
                      gap,
                      Row(children: [
                        _field(customer['Country']!, 'Land'),
                        gap,
                        _field(customer['Email']!, 'E-mailadres', flex: 2),
                      ]),
                    ]),
                  ),
                  const SizedBox(width: 32),
                  Expanded(
                    flex: 2,
                    child: Column(children: [
                      Row(children: [_dateField('Factuurdatum', invoiceDate, () => _pickDate(false))]),
                      gap,
                      Row(children: [_dateField('Vervaldatum', dueDate, () => _pickDate(true))]),
                      gap,
                      Row(children: [
                        _field(number, 'Factuurnummer', hint: wasDefinitive ? null : 'automatisch: $nextNumber'),
                      ]),
                      gap,
                      Row(children: [_field(description, 'Omschrijving (in de lijst)', hint: 'eerste factuurregel')]),
                    ]),
                  ),
                ]),
                const SizedBox(height: 28),
                const Row(children: [
                  SizedBox(width: 90, child: Text('Aantal', style: TextStyle(fontWeight: FontWeight.w600))),
                  SizedBox(width: 12),
                  Expanded(child: Text('Beschrijving', style: TextStyle(fontWeight: FontWeight.w600))),
                  SizedBox(width: 12),
                  SizedBox(width: 120, child: Text('Stuksprijs', style: TextStyle(fontWeight: FontWeight.w600))),
                  SizedBox(width: 12),
                  SizedBox(width: 80, child: Text('Btw %', style: TextStyle(fontWeight: FontWeight.w600))),
                  SizedBox(width: 130, child: Text('Bedrag', textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w600))),
                  SizedBox(width: 44),
                ]),
                const SizedBox(height: 8),
                for (final line in lines)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(children: [
                      SizedBox(width: 90, child: TextField(controller: line.quantity, onChanged: (_) => setState(() {}))),
                      gap,
                      Expanded(child: TextField(controller: line.description, maxLines: null)),
                      gap,
                      SizedBox(
                        width: 120,
                        child: TextField(
                          controller: line.price,
                          decoration: const InputDecoration(prefixText: '€ '),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      gap,
                      SizedBox(width: 80, child: TextField(controller: line.vat, onChanged: (_) => setState(() {}))),
                      SizedBox(width: 130, child: Text(money(line.amount), textAlign: TextAlign.right)),
                      SizedBox(
                        width: 44,
                        child: IconButton(
                          tooltip: 'Regel verwijderen',
                          onPressed: lines.length == 1 ? null : () => setState(() => lines.remove(line)),
                          icon: const Icon(Icons.close, size: 18),
                        ),
                      ),
                    ]),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => setState(() => lines.add(_Line())),
                    icon: const Icon(Icons.add),
                    label: const Text('Regel toevoegen'),
                  ),
                ),
                const Divider(height: 28),
                for (final row in [
                  ('Totaalbedrag excl. btw', excl, false),
                  ('Btw', vat, false),
                  ('Totaalbedrag incl. btw', excl + vat, true),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 44, bottom: 6),
                    child: Row(children: [
                      Expanded(
                        child: Text(row.$1,
                            textAlign: TextAlign.right, style: TextStyle(fontWeight: row.$3 ? FontWeight.w700 : null)),
                      ),
                      SizedBox(
                        width: 150,
                        child: Text(money(row.$2),
                            textAlign: TextAlign.right, style: TextStyle(fontWeight: row.$3 ? FontWeight.w700 : null)),
                      ),
                    ]),
                  ),
                const SizedBox(height: 16),
                Row(children: [_field(notes, 'Opmerking onderaan de factuur', maxLines: 3)]),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
