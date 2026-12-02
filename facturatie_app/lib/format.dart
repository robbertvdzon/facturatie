import 'package:flutter/material.dart';

import 'api.dart';

num toNum(dynamic value) => value is num ? value : num.tryParse('$value') ?? 0;

/// € 12.104,00; negatief als -€ 400,00
String money(dynamic value) {
  final amount = toNum(value);
  final fixed = amount.abs().toStringAsFixed(2);
  final parts = fixed.split('.');
  final whole = parts[0].replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '.');
  return '${amount < 0 ? '-' : ''}€ $whole,${parts[1]}';
}

/// Aantal zoals op de factuur: zonder overbodige nullen en met een punt (136, 1.5, 0.25).
String quantity(dynamic value) {
  final n = toNum(value);
  return n == n.roundToDouble() ? n.round().toString() : n.toString();
}

/// Getal zonder overbodige decimalen, met komma: 136 of 7,5.
String plain(dynamic value) {
  final n = toNum(value);
  final text = n == n.roundToDouble() ? n.round().toString() : n.toString();
  return text.replaceAll('.', ',');
}

/// Leest invoer met punt of komma als decimaalteken.
double? parseNumber(String text) {
  var t = text.trim().replaceAll('€', '').replaceAll(' ', '');
  if (t.contains(',')) t = t.replaceAll('.', '').replaceAll(',', '.');
  return double.tryParse(t);
}

/// jjjj-mm-dd → dd/mm/jjjj
String date(dynamic iso) {
  final text = '${iso ?? ''}';
  if (text.length < 10) return text;
  return '${text.substring(8, 10)}/${text.substring(5, 7)}/${text.substring(0, 4)}';
}

String isoDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

const statusLabels = {
  'CONCEPT': 'Concept',
  'OPEN': 'Nog niet betaald',
  'OVERDUE': 'Nog niet betaald: verlopen',
  'LIKELY': 'Waarschijnlijk betaald',
  'PAID': 'Betaald',
  'CREDITED': 'Gecrediteerd',
  'CREDIT': 'Creditfactuur',
};

Color statusColor(String status) => switch (status) {
  'PAID' => const Color(0xFF1E9E6A),
  'OVERDUE' => const Color(0xFFE5432D),
  'OPEN' => const Color(0xFFE08A00),
  'LIKELY' => const Color(0xFF2F7DD1),
  _ => const Color(0xFF7A8794),
};

class StatusBadge extends StatelessWidget {
  const StatusBadge(this.view, {super.key});
  final Map<String, dynamic> view;

  @override
  Widget build(BuildContext context) {
    final status = view['status'] as String;
    final paidOn = view['invoice']['paidOn'];
    final label = status == 'PAID' && paidOn != null
        ? 'Betaald op ${date(paidOn)}'
        : statusLabels[status] ?? status;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(color: statusColor(status), borderRadius: BorderRadius.circular(3)),
      child: Text(label,
          style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
    );
  }
}

void showError(BuildContext context, Object error) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(error is ApiException ? error.message : '$error'),
    backgroundColor: Theme.of(context).colorScheme.error,
  ));
}

void showInfo(BuildContext context, String message) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

Future<bool> confirm(BuildContext context, String title, String message, {String action = 'Ja'}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuleren')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
        ],
      ),
    ) ??
    false;

/// Kiest een datum; geeft jjjj-mm-dd terug.
Future<String?> pickDate(BuildContext context, String? current) async {
  final initial = DateTime.tryParse(current ?? '') ?? DateTime.now();
  final picked = await showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: DateTime(2000),
    lastDate: DateTime(2100),
  );
  return picked == null ? null : isoDate(picked);
}

/// Pagina-opmaak: titel met knoppen rechts, daaronder de inhoud.
class AppPage extends StatelessWidget {
  const AppPage({super.key, required this.title, this.actions = const [], required this.child, this.back});
  final String title;
  final List<Widget> actions;
  final Widget child;
  final VoidCallback? back;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(28, 22, 28, 0),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        if (back != null)
          IconButton(onPressed: back, icon: const Icon(Icons.arrow_back), tooltip: 'Terug'),
        Expanded(
          child: Text(title, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
        ),
        Wrap(spacing: 10, children: actions),
      ]),
      const SizedBox(height: 16),
      Expanded(child: child),
    ]),
  );
}

/// Laadt gegevens en toont een spinner of foutmelding tot ze er zijn.
class Loader extends StatelessWidget {
  const Loader({super.key, required this.loading, this.error, required this.retry, required this.builder});
  final bool loading;
  final Object? error;
  final VoidCallback retry;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    if (error != null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('$error'),
          const SizedBox(height: 12),
          OutlinedButton(onPressed: retry, child: const Text('Opnieuw proberen')),
        ]),
      );
    }
    if (loading) return const Center(child: CircularProgressIndicator());
    return builder(context);
  }
}
