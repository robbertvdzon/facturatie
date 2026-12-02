import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:go_router/go_router.dart';
import 'package:google_sign_in/google_sign_in.dart';

import 'api.dart';
import 'bank_screen.dart';
import 'browser.dart';
import 'contacts_screen.dart';
import 'invoice_detail_screen.dart';
import 'invoice_edit_screen.dart';
import 'invoices_screen.dart';
import 'overview_screen.dart';
import 'settings_screen.dart';

/// De OAuth-web-client-ID komt via een build-time waarde (`--dart-define=GOOGLE_CLIENT_ID=...`).
const googleClientId = String.fromEnvironment('GOOGLE_CLIENT_ID', defaultValue: '');

/// Alleen `true` voor lokaal testen/previews: de backend slaat de login dan ook over
/// (`FACT_PREVIEW_SKIP_GOOGLE_AUTH`).
const skipGoogleAuth = bool.fromEnvironment('SKIP_GOOGLE_AUTH', defaultValue: false);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const FacturatieApp());
}

const _sidebar = Color(0xFF2E4252);
// Iets donkerder dan de zijbalk, zodat het beeldmerk daar zichtbaar blijft.
const _logoBackground = Color(0xFF1D2D3A);
const _sidebarActive = Color(0xFF1D2D3A);
const _accent = Color(0xFF00B88A);

final _router = GoRouter(
  initialLocation: '/facturen',
  routes: [
    ShellRoute(
      builder: (context, state, child) => AuthGate(location: state.uri.path, child: child),
      routes: [
        GoRoute(path: '/', redirect: (_, _) => '/facturen'),
        GoRoute(path: '/facturen', pageBuilder: (_, _) => const NoTransitionPage(child: InvoicesScreen())),
        GoRoute(
          path: '/facturen/nieuw',
          pageBuilder: (_, _) => const NoTransitionPage(child: InvoiceEditScreen()),
        ),
        GoRoute(
          path: '/facturen/:id',
          pageBuilder: (_, state) => NoTransitionPage(
            child: InvoiceDetailScreen(key: ValueKey(state.pathParameters['id']), id: state.pathParameters['id']!),
          ),
        ),
        GoRoute(
          path: '/facturen/:id/bewerken',
          pageBuilder: (_, state) => NoTransitionPage(
            child: InvoiceEditScreen(key: ValueKey(state.pathParameters['id']), id: state.pathParameters['id']),
          ),
        ),
        GoRoute(path: '/contacten', pageBuilder: (_, _) => const NoTransitionPage(child: ContactsScreen())),
        GoRoute(
          path: '/bank',
          pageBuilder: (_, state) => NoTransitionPage(
            child: BankScreen(
              key: ValueKey('bank-${state.uri.queryParameters['tx']}'),
              transactionId: state.uri.queryParameters['tx'],
            ),
          ),
        ),
        GoRoute(path: '/overzicht', pageBuilder: (_, _) => const NoTransitionPage(child: OverviewScreen())),
        GoRoute(path: '/instellingen', pageBuilder: (_, _) => const NoTransitionPage(child: SettingsScreen())),
      ],
    ),
  ],
);

class FacturatieApp extends StatelessWidget {
  const FacturatieApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp.router(
    routerConfig: _router,
    title: 'Facturatie',
    debugShowCheckedModeBanner: false,
    locale: const Locale('nl'),
    supportedLocales: const [Locale('nl')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(seedColor: _accent, primary: _accent, surface: Colors.white),
      scaffoldBackgroundColor: const Color(0xFFF5F6F7),
      dialogTheme: const DialogThemeData(backgroundColor: Colors.white, surfaceTintColor: Colors.transparent),
      popupMenuTheme: const PopupMenuThemeData(color: Colors.white),
      cardTheme: const CardThemeData(
        color: Colors.white,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(6)),
          side: BorderSide(color: Color(0xFFE3E6E9)),
        ),
      ),
      inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder(), isDense: true),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          foregroundColor: const Color(0xFF2E4252),
        ),
      ),
    ),
  );
}

/// Laadt de sessie en toont ofwel het loginscherm, ofwel de app met het menu links.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key, required this.location, required this.child});
  final String location;
  final Widget child;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  // Lazy: zonder Google-login (lokaal testen) wordt de Google-bibliotheek niet geladen.
  late final googleSignIn = GoogleSignIn(
    clientId: googleClientId.isEmpty ? null : googleClientId,
    scopes: const ['email'],
  );
  var initialized = false;
  var loading = false;
  String? error;

  @override
  void initState() {
    super.initState();
    api.onUnauthorized = () {
      if (mounted) setState(() {});
    };
    _restore();
    if (!skipGoogleAuth) googleSignIn.onCurrentUserChanged.listen(_handleAccount);
  }

  Future<void> _restore() async {
    await api.restore();
    if (skipGoogleAuth && api.token == null) {
      api.token = 'preview';
      api.username = 'preview';
    }
    if (mounted) setState(() => initialized = true);
  }

  Future<void> _handleAccount(GoogleSignInAccount? account) async {
    if (account == null || loading) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final idToken = (await account.authentication).idToken;
      if (idToken == null) throw Exception('Geen Google ID-token ontvangen. Controleer de OAuth-client-ID.');
      await api.loginWithGoogle(idToken);
    } catch (e) {
      error = '$e';
      await googleSignIn.signOut().catchError((_) => null);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _logout() async {
    await api.logout();
    if (!skipGoogleAuth) await googleSignIn.signOut().catchError((_) => null);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (!initialized) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (api.token == null) return _login(context);
    return Scaffold(
      body: Row(children: [
        _Sidebar(location: widget.location, onLogout: _logout, onAdministrationChanged: () => setState(() {})),
        // Een andere administratie laadt alle schermen opnieuw.
        Expanded(child: KeyedSubtree(key: ValueKey('admin-${api.administration}'), child: widget.child)),
      ]),
    );
  }

  Widget _login(BuildContext context) => Scaffold(
    body: Center(
      child: SizedBox(
        width: 420,
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Center(child: AppLogo(size: 64)),
                const SizedBox(height: 12),
                const Text('Facturatie', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                const Text('Log in met Google om verder te gaan.', style: TextStyle(color: Color(0xFF6B7480))),
                const SizedBox(height: 24),
                Center(
                  child: loading
                      ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                      : SizedBox(height: 40, child: renderGoogleButton()),
                ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _Sidebar extends StatefulWidget {
  const _Sidebar({required this.location, required this.onLogout, required this.onAdministrationChanged});
  final String location;
  final VoidCallback onLogout;
  final VoidCallback onAdministrationChanged;

  @override
  State<_Sidebar> createState() => _SidebarState();
}

class _SidebarState extends State<_Sidebar> {
  List<Map<String, dynamic>> administrations = [];
  String get location => widget.location;
  VoidCallback get onLogout => widget.onLogout;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_Sidebar old) {
    super.didUpdateWidget(old);
    // Na het opslaan van de instellingen kan de bedrijfsnaam veranderd zijn.
    if (old.location != widget.location && old.location == '/instellingen') _load();
  }

  Future<void> _load() async {
    try {
      final result = await api.get('/api/v1/administrations') as Map;
      final list = (result['administrations'] as List).cast<Map<String, dynamic>>();
      // Een opgeslagen keuze die niet meer bestaat vervalt.
      if (api.administration != null && !list.any((a) => a['owner'] == api.administration)) {
        await api.setAdministration(null);
        widget.onAdministrationChanged();
      }
      if (mounted) setState(() => administrations = list);
    } catch (_) {}
  }

  Future<void> _switch(String owner) async {
    final own = administrations.firstWhere((a) => a['owner'] == owner)['own'] == true;
    await api.setAdministration(own ? null : owner);
    widget.onAdministrationChanged();
    if (mounted) context.go('/facturen');
  }

  /// Keuze van de administratie; alleen zichtbaar als er meer dan één is.
  Widget _administrationPicker() {
    final current = api.administration ?? administrations.where((a) => a['own'] == true).map((a) => a['owner']).firstOrNull;
    if (administrations.length < 2 || current == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Administratie', style: TextStyle(color: Colors.white60, fontSize: 11)),
        const SizedBox(height: 4),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(color: _sidebarActive, borderRadius: BorderRadius.circular(5)),
          child: DropdownButton<String>(
            value: current as String,
            isExpanded: true,
            underline: const SizedBox.shrink(),
            dropdownColor: _sidebarActive,
            iconEnabledColor: Colors.white70,
            style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
            items: [
              for (final a in administrations)
                DropdownMenuItem(value: a['owner'] as String, child: Text('${a['name']}', overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (owner) => owner == null || owner == current ? null : _switch(owner),
          ),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget item(String path, IconData icon, String label) {
      final active = location.startsWith(path);
      return Material(
        color: active ? _sidebarActive : Colors.transparent,
        child: InkWell(
          onTap: () => context.go(path),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
            child: Row(children: [
              Icon(icon, color: Colors.white70, size: 20),
              const SizedBox(width: 12),
              Text(label, style: const TextStyle(color: Colors.white, fontSize: 15)),
            ]),
          ),
        ),
      );
    }

    return Container(
      width: 230,
      color: _sidebar,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 22, 20, 14),
          child: Row(children: [
            AppLogo(size: 28),
            SizedBox(width: 10),
            Text('Facturatie', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
          ]),
        ),
        _administrationPicker(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
          child: FilledButton.icon(
            onPressed: () => context.go('/facturen/nieuw'),
            icon: const Icon(Icons.add),
            label: const Text('Nieuwe factuur'),
          ),
        ),
        item('/facturen', Icons.description_outlined, 'Facturen'),
        item('/contacten', Icons.contacts_outlined, 'Contacten'),
        item('/bank', Icons.account_balance_outlined, 'Bank'),
        item('/overzicht', Icons.bar_chart, 'Jaaroverzicht'),
        item('/instellingen', Icons.settings_outlined, 'Instellingen'),
        const Spacer(),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 12, 14),
          child: Row(children: [
            Expanded(
              child: Text(api.username ?? '',
                  overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12)),
            ),
            IconButton(
              onPressed: onLogout,
              tooltip: 'Uitloggen',
              icon: const Icon(Icons.logout, color: Colors.white70, size: 18),
            ),
          ]),
        ),
      ]),
    );
  }
}

/// Het beeldmerk: een F van drie afgeronde balkjes (zelfde ontwerp als web/favicon.svg).
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, required this.size});
  final double size;

  @override
  Widget build(BuildContext context) {
    final u = size / 64;
    Widget bar(double left, double top, double width, double height, Color color) => Positioned(
      left: left * u,
      top: top * u,
      width: width * u,
      height: height * u,
      child: DecoratedBox(
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(7 * u)),
      ),
    );
    return SizedBox(
      width: size,
      height: size,
      child: DecoratedBox(
        decoration: BoxDecoration(color: _logoBackground, borderRadius: BorderRadius.circular(20 * u)),
        child: Stack(children: [
          bar(12, 10, 14, 44, _accent),
          bar(30, 10, 24, 14, Colors.white),
          bar(30, 28, 16, 14, Colors.white),
        ]),
      ),
    );
  }
}
