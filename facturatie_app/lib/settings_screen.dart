import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'api.dart';
import 'format.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  Map<String, dynamic>? settings;
  Object? error;
  var busy = false;
  String bankIban = '';
  String? importProgress;
  var showUnitPrice = true;

  static const fields = {
    'name': 'Bedrijfsnaam',
    'address': 'Adres',
    'postcode': 'Postcode',
    'city': 'Plaats',
    'vatNumber': 'Btw-nummer',
    'kvkNumber': 'KVK-nummer',
    'phone': 'Telefoon',
    'email': 'E-mailadres',
    'iban': 'IBAN (op de factuur)',
    'bic': 'BIC',
    'paymentTermDays': 'Betaaltermijn in dagen',
  };
  final controllers = {
    for (final key in [...fields.keys, 'paymentText']) key: TextEditingController(),
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _apply(dynamic result) {
    settings = Map<String, dynamic>.from(result as Map);
    final company = settings!['company'] as Map<String, dynamic>;
    for (final e in controllers.entries) {
      e.value.text = '${company[e.key] ?? ''}';
    }
    bankIban = '${company['bankIban'] ?? ''}';
    showUnitPrice = company['showUnitPrice'] != false;
  }

  Future<void> _load() async {
    setState(() => error = null);
    try {
      final result = await api.get('/api/v1/settings');
      if (mounted) setState(() => _apply(result));
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  Future<void> _save() async {
    setState(() => busy = true);
    try {
      final result = await api.put('/api/v1/settings/company', {
        for (final e in controllers.entries)
          e.key: e.key == 'paymentTermDays' ? int.tryParse(e.value.text.trim()) ?? 30 : e.value.text,
        'bankIban': bankIban,
        'showUnitPrice': showUnitPrice,
      });
      if (!mounted) return;
      setState(() => _apply(result));
      showInfo(context, 'Instellingen opgeslagen.');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// Voert een briefpapier-actie uit en ververst de instellingen met het antwoord.
  Future<void> _background(Future<dynamic> Function() action) async {
    setState(() => busy = true);
    try {
      final result = await action();
      if (!mounted) return;
      setState(() => _apply(result));
      showInfo(context, 'Opmaak bijgewerkt.');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _pickBackground() async {
    final picked = await FilePicker.pickFiles(
      dialogTitle: 'Kies het briefpapier (staande A4)',
      type: FileType.custom,
      allowedExtensions: const ['jpg', 'jpeg', 'png'],
    );
    if (picked.isEmpty || !mounted) return;
    final bytes = await picked.first.xFile.readAsBytes();
    final png = picked.first.name.toLowerCase().endsWith('.png');
    await _background(() => api.putBytes('/api/v1/settings/background', bytes, png ? 'image/png' : 'image/jpeg'));
  }

  Future<void> _import() async {
    final picked = await FilePicker.pickFiles(
      dialogTitle: 'Kies het exportbestand uit Rompslomp',
      type: FileType.custom,
      allowedExtensions: const ['json'],
    );
    if (picked.isEmpty || !mounted) return;
    // Meteen laten zien dat er iets gebeurt: een groot bestand lezen duurt even.
    setState(() {
      busy = true;
      importProgress = 'Bestand lezen…';
    });
    try {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final bytes = await picked.first.xFile.readAsBytes();
      if (!mounted) return;
      setState(() => importProgress = 'Bestand van ${(bytes.length / 1000000).round()} MB verwerken…');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final export = Map<String, dynamic>.from(jsonDecode(utf8.decode(bytes)) as Map);
      // Met alle PDF's kan het bestand ruim honderd MB zijn: in delen versturen.
      final invoices = (export['invoices'] as List? ?? const []);
      const batchSize = 8;
      final r = <String, dynamic>{'invoicesAdded': 0, 'invoicesUpdated': 0};
      for (var start = 0; start == 0 || start < invoices.length; start += batchSize) {
        final end = (start + batchSize).clamp(0, invoices.length);
        if (mounted) setState(() => importProgress = 'Bezig met inlezen: $end van ${invoices.length} facturen');
        final part = await api.post('/api/v1/import/rompslomp', {
          // Bedrijfsgegevens en contacten gaan alleen met het eerste deel mee.
          if (start == 0) 'company': export['company'],
          if (start == 0) 'contacts': export['contacts'] ?? const [],
          'invoices': invoices.sublist(start, end),
        }) as Map;
        if (start == 0) r.addAll(Map<String, dynamic>.from(part));
        r['invoicesAdded'] = (start == 0 ? 0 : r['invoicesAdded'] as int) + (part['invoicesAdded'] as int);
        r['invoicesUpdated'] = (start == 0 ? 0 : r['invoicesUpdated'] as int) + (part['invoicesUpdated'] as int);
      }
      await _load();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Import klaar'),
          content: Text('Facturen: ${r['invoicesAdded']} nieuw, ${r['invoicesUpdated']} bijgewerkt.\n'
              'Contacten: ${r['contactsAdded']} nieuw, ${r['contactsUpdated']} bijgewerkt.\n'
              '${r['companyImported'] == true ? 'Je bedrijfsgegevens zijn overgenomen.' : 'Je bedrijfsgegevens zijn niet gewijzigd.'}'),
          actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Sluiten'))],
        ),
      );
    } catch (e) {
      if (mounted) showError(context, e is FormatException ? 'Dit is geen geldig exportbestand.' : e);
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          importProgress = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AppPage(
    title: 'Instellingen',
    actions: [
      if (settings != null) FilledButton(onPressed: busy ? null : _save, child: const Text('Opslaan')),
    ],
    child: Loader(loading: settings == null, error: error, retry: _load, builder: _content),
  );

  Widget _content(BuildContext context) {
    final accounts = (settings!['bankAccounts'] as List).cast<Map<String, dynamic>>();
    final ibans = {'', bankIban, for (final a in accounts) '${a['iban']}'};
    String accountLabel(String iban) {
      if (iban.isEmpty) return 'Dezelfde rekening als op de factuur';
      final name = accounts.where((a) => a['iban'] == iban).map((a) => '${a['name']}').firstOrNull;
      return name == null || name.isEmpty ? iban : '$iban — $name';
    }

    const heading = TextStyle(fontSize: 17, fontWeight: FontWeight.w600);
    const hint = TextStyle(color: Color(0xFF6B7480));
    Widget section(List<Widget> children) => Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      ),
    );
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 28),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            section([
              const Text('Mijn onderneming', style: heading),
              const SizedBox(height: 4),
              const Text('Deze gegevens staan als afzender op je facturen.', style: hint),
              const SizedBox(height: 8),
              Wrap(spacing: 12, runSpacing: 12, children: [
                for (final e in fields.entries)
                  SizedBox(
                    width: 400,
                    child: TextField(controller: controllers[e.key], decoration: InputDecoration(labelText: e.value)),
                  ),
              ]),
            ]),
            const SizedBox(height: 16),
            section([
              const Text('Betaalcontrole via de bank', style: heading),
              const SizedBox(height: 4),
              const Text(
                  'De bijschrijvingen komen uit de bankkoppeling van Robberts assistent. Kies op welke rekening jouw '
                  'facturen betaald worden; staat het factuurnummer in een bijschrijving met het juiste bedrag, dan '
                  'wordt de factuur vanzelf als betaald gemarkeerd.',
                  style: hint),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: bankIban,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Rekening waarop facturen binnenkomen'),
                items: [for (final iban in ibans) DropdownMenuItem(value: iban, child: Text(accountLabel(iban)))],
                onChanged: (v) => setState(() => bankIban = v ?? ''),
              ),
              if (settings!['bankWarning'] != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('${settings!['bankWarning']}', style: const TextStyle(color: Color(0xFFE08A00))),
                ),
            ]),
            const SizedBox(height: 16),
            section([
              const Text('Opmaak van de factuur', style: heading),
              const SizedBox(height: 4),
              const Text(
                  'Briefpapier is een afbeelding die de hele A4 vult en achter de factuur komt (JPEG of PNG, staand). '
                  'Bij het importeren uit Rompslomp worden briefpapier, stuksprijs en betaaltekst van je nieuwste factuur overgenomen.',
                  style: hint),
              const SizedBox(height: 12),
              Wrap(spacing: 12, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(settings!['hasBackground'] == true ? 'Briefpapier ingesteld' : 'Geen briefpapier',
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                OutlinedButton.icon(
                  onPressed: busy ? null : _pickBackground,
                  icon: const Icon(Icons.image_outlined, size: 18),
                  label: const Text('Afbeelding kiezen'),
                ),
                OutlinedButton(
                  onPressed: busy ? null : () => _background(() => api.post('/api/v1/settings/background/from-import')),
                  child: const Text('Opmaak overnemen uit Rompslomp-factuur'),
                ),
                if (settings!['hasBackground'] == true)
                  OutlinedButton(
                    onPressed: busy ? null : () => _background(() => api.delete('/api/v1/settings/background')),
                    child: const Text('Verwijderen'),
                  ),
              ]),
              CheckboxListTile(
                value: showUnitPrice,
                onChanged: (v) => setState(() => showUnitPrice = v ?? true),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('Stuksprijs onder elke factuurregel tonen'),
              ),
              const SizedBox(height: 8),
              const Text(
                  'Betaaltekst onder de factuur. Leeg laten geeft de standaardzin. Je kunt {bedrag}, {vervaldatum}, '
                  '{iban}, {nummer} en {bedrijf} gebruiken.',
                  style: hint),
              const SizedBox(height: 12),
              TextField(
                controller: controllers['paymentText'],
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Betaaltekst',
                  hintText: 'Gelieve dit bedrag van {bedrag} over te maken voor: {vervaldatum} op rekeningnummer: {iban} '
                      't.n.v. {bedrijf} o.v.v. "Factuur {nummer}".',
                ),
              ),
            ]),
            const SizedBox(height: 16),
            section([
              const Text('Importeren uit Rompslomp', style: heading),
              const SizedBox(height: 4),
              const Text(
                  'Eenmalige overstap: maak met het exportscript (tools/rompslomp-export.js, zie de README) een '
                  'bestand van al je facturen, contacten en PDF\'s in Rompslomp en lees dat hier in. Nog een keer '
                  'inlezen mag: bestaande facturen worden bijgewerkt en niets wordt dubbel aangemaakt.',
                  style: hint),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: busy ? null : _import,
                  icon: const Icon(Icons.upload_file, size: 18),
                  label: const Text('Exportbestand inlezen'),
                ),
              ),
              if (importProgress != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Row(children: [
                    const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                    const SizedBox(width: 12),
                    Expanded(child: Text(importProgress!, style: const TextStyle(fontWeight: FontWeight.w600))),
                  ]),
                ),
            ]),
            const SizedBox(height: 16),
            Text('Ingelogd als ${api.username ?? ''}', style: hint),
          ]),
        ),
      ),
    );
  }
}
