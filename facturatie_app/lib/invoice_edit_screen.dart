import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'api.dart';
import 'contacts_screen.dart';
import 'format.dart';

class _Line {
  _Line({String quantity = '1', String description = '', String price = '', this.vatRate = 21})
    : quantity = TextEditingController(text: quantity),
      description = TextEditingController(text: description),
      price = TextEditingController(text: price);
  final TextEditingController quantity, description, price;
  num vatRate;

  double get amount => ((parseNumber(quantity.text) ?? 0) * (parseNumber(price.text) ?? 0) * 100).roundToDouble() / 100;
  Map<String, dynamic> toJson() => {
    'quantity': parseNumber(quantity.text) ?? 0,
    'description': description.text.trim(),
    'unitPrice': parseNumber(price.text) ?? 0,
    'vatRate': vatRate,
  };
}

/// Nieuwe factuur of een bestaande bewerken. De indeling volgt het scherm "Nieuwe factuur" van
/// Rompslomp: contact kiezen, factuurregels, datum, eigenschappen.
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
  final introduction = TextEditingController();
  final notes = TextEditingController();
  final customer = {
    for (final key in ['Name', 'Contact', 'Address', 'Postcode', 'City', 'Country', 'Email'])
      key: TextEditingController(),
  };
  var lines = <_Line>[_Line()];

  static const vatLabels = {21: 'hoog (21.0%)', 9: 'laag (9.0%)', 0: 'geen (0%)'};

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
        introduction.text = '${i['introduction'] ?? ''}';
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
              vatRate: toNum(l['vatRate']),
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

  String _contactName(Map<String, dynamic> c) => '${c['companyName']}'.isEmpty ? '${c['contactName']}' : '${c['companyName']}';

  void _selectContact(String? id) {
    setState(() => contactId = id);
    final c = contacts.where((c) => c['id'] == id).firstOrNull;
    if (c == null) return;
    customer['Name']!.text = _contactName(c);
    customer['Contact']!.text = '${c['companyName']}'.isEmpty ? '' : '${c['contactName']}';
    customer['Address']!.text = '${c['address']}';
    customer['Postcode']!.text = '${c['postcode']}';
    customer['City']!.text = '${c['city']}';
    customer['Country']!.text = '${c['country']}';
    customer['Email']!.text = '${c['email']}';
  }

  Future<void> _newContact() async {
    final created = await editContactDialog(context);
    if (created == null || created['id'] == null || !mounted) return;
    setState(() => contacts = [...contacts, created]..sort((a, b) => _contactName(a).toLowerCase().compareTo(_contactName(b).toLowerCase())));
    _selectContact(created['id'] as String);
  }

  Future<void> _pickDate(bool due) async {
    final picked = await pickDate(context, due ? dueDate : invoiceDate);
    if (picked == null) return;
    if (due) {
      setState(() => dueDate = picked);
    } else {
      // De vervaldatum schuift mee met de betaaltermijn.
      invoiceDate = picked;
      dueDate = isoDate(DateTime.parse(picked).add(Duration(days: termDays)));
      await _loadNextNumber().catchError((_) {});
      if (mounted) setState(() {});
    }
  }

  Future<void> _save() async {
    setState(() => busy = true);
    try {
      final body = {
        // Een nieuwe factuur begint als concept; definitief maken gebeurt op de factuurpagina.
        'definitive': wasDefinitive,
        'number': number.text.trim().isEmpty ? null : number.text.trim(),
        'date': invoiceDate,
        'dueDate': dueDate,
        'contactId': contactId,
        for (final e in customer.entries) 'customer${e.key}': e.value.text,
        'description': description.text,
        'introduction': introduction.text,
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

  void _cancel() => context.go(widget.id == null ? '/facturen' : '/facturen/${widget.id}');

  @override
  Widget build(BuildContext context) => AppPage(
    title: widget.id == null ? 'Nieuwe factuur' : (wasDefinitive ? 'Factuur bewerken' : 'Conceptfactuur bewerken'),
    back: _cancel,
    child: Loader(loading: loading, error: error, retry: _load, builder: _form),
  );

  static const _label = TextStyle(fontSize: 14, fontWeight: FontWeight.w600);
  static const _hint = TextStyle(fontSize: 12, color: Color(0xFF6B7480));

  Widget _section(String title, List<Widget> children) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
          child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.all(20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
        ),
      ]),
    ),
  );

  /// Label boven het veld, zoals in Rompslomp.
  Widget _labelled(String label, Widget field, {String? help}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: _label),
      const SizedBox(height: 6),
      field,
      if (help != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(help, style: _hint)),
    ],
  );

  Widget _dateField(String value, VoidCallback onTap) => InkWell(
    onTap: onTap,
    child: InputDecorator(
      decoration: const InputDecoration(suffixIcon: Icon(Icons.calendar_month_outlined, size: 20)),
      child: Text(date(value)),
    ),
  );

  Widget _form(BuildContext context) {
    final excl = lines.fold<double>(0, (s, l) => s + l.amount);
    final baseByRate = <num, double>{};
    for (final l in lines) {
      baseByRate[l.vatRate] = (baseByRate[l.vatRate] ?? 0) + l.amount;
    }
    final vat = baseByRate.entries.fold<double>(0, (s, e) => s + (e.key * e.value).roundToDouble() / 100);
    final address = [
      customer['Name']!.text,
      if (customer['Contact']!.text.isNotEmpty) 'T.a.v. ${customer['Contact']!.text}',
      customer['Address']!.text,
      '${customer['Postcode']!.text} ${customer['City']!.text}'.trim(),
      customer['Country']!.text,
    ].where((l) => l.trim().isNotEmpty).toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 28),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1180),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _section('Kies je contact', [
              Row(children: [
                Expanded(
                  flex: 2,
                  child: DropdownButtonFormField<String?>(
                    key: ValueKey('contact-$contactId-${contacts.length}'),
                    initialValue: contactId,
                    isExpanded: true,
                    hint: const Text('Kies een bestaand contact…'),
                    items: [
                      for (final c in contacts) DropdownMenuItem(value: c['id'] as String, child: Text(_contactName(c))),
                    ],
                    onChanged: _selectContact,
                  ),
                ),
                const SizedBox(width: 24),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: busy ? null : _newContact,
                    icon: const Icon(Icons.add),
                    label: const Text('Nieuw contact'),
                  ),
                ),
              ]),
              if (address.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: Text(address.join('\n'), style: const TextStyle(height: 1.4)),
                ),
              Theme(
                data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: const EdgeInsets.only(bottom: 4),
                  title: const Text('Klantgegevens op deze factuur aanpassen', style: _hint),
                  children: [
                    for (final row in [
                      [('Name', 'Naam klant', 2), ('Contact', 'T.a.v.', 1)],
                      [('Address', 'Adres', 2), ('Postcode', 'Postcode', 1)],
                      [('City', 'Plaats', 1), ('Country', 'Land', 1), ('Email', 'E-mailadres', 1)],
                    ])
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Row(children: [
                          for (final (index, f) in row.indexed) ...[
                            if (index > 0) const SizedBox(width: 12),
                            Expanded(
                              flex: f.$3,
                              child: TextField(
                                controller: customer[f.$1],
                                decoration: InputDecoration(labelText: f.$2),
                                onChanged: (_) => setState(() {}),
                              ),
                            ),
                          ],
                        ]),
                      ),
                  ],
                ),
              ),
            ]),
            _section('Factuurregels', [
              const Row(children: [
                SizedBox(width: 90, child: Text('Aantal', style: _label)),
                SizedBox(width: 12),
                Expanded(child: Text('Beschrijving', style: _label)),
                SizedBox(width: 12),
                SizedBox(width: 150, child: Text('Stuksprijs\nexcl. btw', textAlign: TextAlign.right, style: _label)),
                SizedBox(width: 12),
                SizedBox(width: 160, child: Text('Btw', textAlign: TextAlign.center, style: _label)),
                SizedBox(width: 12),
                SizedBox(width: 150, child: Text('Totaal', textAlign: TextAlign.right, style: _label)),
                SizedBox(width: 44),
              ]),
              const SizedBox(height: 10),
              for (final line in lines)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    SizedBox(
                      width: 90,
                      child: TextField(controller: line.quantity, textAlign: TextAlign.right, onChanged: (_) => setState(() {})),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: line.description,
                        maxLines: null,
                        decoration: const InputDecoration(hintText: 'Beschrijving'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 150,
                      child: TextField(
                        controller: line.price,
                        textAlign: TextAlign.right,
                        decoration: const InputDecoration(prefixText: '€ ', hintText: '0,00'),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 160,
                      child: DropdownButtonFormField<num>(
                        initialValue: line.vatRate,
                        isExpanded: true,
                        items: [
                          for (final rate in {...vatLabels.keys, line.vatRate})
                            DropdownMenuItem(value: rate, child: Text(vatLabels[rate] ?? '${plain(rate)}%')),
                        ],
                        onChanged: (v) => setState(() => line.vatRate = v ?? 21),
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 150,
                      child: InputDecorator(
                        decoration: const InputDecoration(filled: true, fillColor: Color(0xFFF1F3F4)),
                        child: Text(money(line.amount), textAlign: TextAlign.right),
                      ),
                    ),
                    SizedBox(
                      width: 44,
                      child: IconButton(
                        tooltip: 'Regel verwijderen',
                        onPressed: lines.length == 1 ? null : () => setState(() => lines.remove(line)),
                        icon: const Icon(Icons.delete_outline, size: 20),
                      ),
                    ),
                  ]),
                ),
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.only(right: 44),
                  child: OutlinedButton.icon(
                    onPressed: () => setState(() => lines.add(_Line())),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Nieuwe regel'),
                  ),
                ),
              ),
              const Divider(height: 36),
              Padding(
                padding: const EdgeInsets.only(right: 44),
                child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                  for (final total in [('Subtotaal excl. btw', excl), ('Btw', vat), ('Totaal incl. btw', excl + vat)])
                    SizedBox(
                      width: 190,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        Text(total.$1, style: _label),
                        const SizedBox(height: 4),
                        Text(money(total.$2), style: const TextStyle(fontSize: 16)),
                      ]),
                    ),
                ]),
              ),
            ]),
            _section('Datum', [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: _labelled('Factuurdatum *', _dateField(invoiceDate, () => _pickDate(false)))),
                const SizedBox(width: 24),
                Expanded(child: _labelled('Vervaldatum *', _dateField(dueDate, () => _pickDate(true)))),
              ]),
            ]),
            _section('Eigenschappen', [
              _labelled('Titel (optioneel):', TextField(controller: description),
                  help: 'Zo staat de factuur in de lijst. Leeg laten gebruikt de eerste factuurregel.'),
              const SizedBox(height: 18),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: _labelled('Introductie bovenaan factuur:', TextField(controller: introduction, maxLines: 4))),
                const SizedBox(width: 24),
                Expanded(child: _labelled('Opmerking onderaan factuur:', TextField(controller: notes, maxLines: 4))),
              ]),
              if (wasDefinitive) ...[
                const SizedBox(height: 18),
                _labelled('Factuurnummer:', TextField(controller: number)),
              ] else ...[
                const SizedBox(height: 14),
                Text('Het factuurnummer wordt toegekend als je de factuur definitief maakt (volgende nummer: $nextNumber).',
                    style: _hint),
              ],
            ]),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              FilledButton(
                onPressed: busy ? null : _save,
                child: Text(widget.id == null ? 'Maak conceptfactuur aan' : 'Factuur opslaan'),
              ),
              const SizedBox(width: 8),
              const Text('of'),
              TextButton(onPressed: busy ? null : _cancel, child: const Text('annuleer')),
            ]),
          ]),
        ),
      ),
    );
  }
}
