import 'package:flutter/material.dart';

import 'api.dart';
import 'format.dart';

const _contactFields = {
  'companyName': 'Bedrijfsnaam',
  'contactName': 'Contactpersoon',
  'address': 'Adres',
  'postcode': 'Postcode',
  'city': 'Plaats',
  'country': 'Land',
  'email': 'E-mailadres',
  'vatNumber': 'Btw-nummer',
  'kvkNumber': 'KVK-nummer',
};

/// Dialoog om een contact aan te maken of te bewerken. Geeft het opgeslagen contact terug,
/// `{'deleted': true}` na verwijderen, of null bij annuleren.
Future<Map<String, dynamic>?> editContactDialog(BuildContext context, [Map<String, dynamic>? contact]) async {
  final controllers = {
    for (final key in _contactFields.keys) key: TextEditingController(text: '${contact?[key] ?? ''}'),
  };
  final action = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(contact == null ? 'Nieuw contact' : 'Contact bewerken'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final e in _contactFields.entries)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: TextField(controller: controllers[e.key], decoration: InputDecoration(labelText: e.value)),
              ),
          ]),
        ),
      ),
      actions: [
        if (contact != null)
          TextButton(
            onPressed: () => Navigator.pop(context, 'delete'),
            child: Text('Verwijderen', style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuleren')),
        FilledButton(onPressed: () => Navigator.pop(context, 'save'), child: const Text('Opslaan')),
      ],
    ),
  );
  if (action == null || !context.mounted) return null;
  try {
    if (action == 'delete') {
      if (!await confirm(context, 'Contact verwijderen',
          'Bestaande facturen van dit contact blijven ongewijzigd bestaan.', action: 'Verwijderen')) {
        return null;
      }
      await api.delete('/api/v1/contacts/${contact!['id']}');
      return {'deleted': true};
    }
    final body = {for (final e in controllers.entries) e.key: e.value.text};
    final saved = contact == null
        ? await api.post('/api/v1/contacts', body)
        : await api.put('/api/v1/contacts/${contact['id']}', body);
    return Map<String, dynamic>.from(saved as Map);
  } catch (e) {
    if (context.mounted) showError(context, e);
    return null;
  }
}

class ContactsScreen extends StatefulWidget {
  const ContactsScreen({super.key});

  @override
  State<ContactsScreen> createState() => _ContactsScreenState();
}

class _ContactsScreenState extends State<ContactsScreen> {
  List<Map<String, dynamic>>? contacts;
  Object? error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => error = null);
    try {
      final result = await api.get('/api/v1/contacts') as Map;
      if (mounted) setState(() => contacts = (result['contacts'] as List).cast<Map<String, dynamic>>());
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  Future<void> _edit([Map<String, dynamic>? contact]) async {
    if (await editContactDialog(context, contact) != null) await _load();
  }

  @override
  Widget build(BuildContext context) => AppPage(
    title: 'Contacten',
    actions: [
      FilledButton.icon(onPressed: () => _edit(), icon: const Icon(Icons.add), label: const Text('Nieuw contact')),
    ],
    child: Loader(
      loading: contacts == null,
      error: error,
      retry: _load,
      builder: (context) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Card(
          child: contacts!.isEmpty
              ? const Center(child: Text('Nog geen contacten.'))
              : ListView.separated(
                  itemCount: contacts!.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final c = contacts![index];
                    final name = '${c['companyName']}'.isEmpty ? '${c['contactName']}' : '${c['companyName']}';
                    final place = [c['address'], c['postcode'], c['city']].where((p) => '$p'.isNotEmpty).join(', ');
                    return ListTile(
                      title: Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text([
                        if ('${c['companyName']}'.isNotEmpty && '${c['contactName']}'.isNotEmpty) '${c['contactName']}',
                        if (place.isNotEmpty) place,
                        if ('${c['email']}'.isNotEmpty) '${c['email']}',
                      ].join(' · ')),
                      trailing: const Icon(Icons.edit_outlined, size: 18),
                      onTap: () => _edit(c),
                    );
                  },
                ),
        ),
      ),
    ),
  );
}
