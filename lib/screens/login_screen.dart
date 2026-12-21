import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../seerr/seerr_client.dart';
import '../theme.dart';
import '../theme_sync.dart';
import '../widgets/prime_intro.dart';
import 'app_shell.dart';

/// Most people sign in to the PR1ME server, so it is offered under the address field.
const kPrimeServer = 'http://jellyfin.pr1me.lol';

/// The PR1ME server, if it matches what has been typed so far (scheme optional).
List<String> serverSuggestions(String typed) {
  String bare(String s) => s.trim().toLowerCase().replaceFirst(RegExp(r'^https?://'), '');
  final t = typed.trim().toLowerCase();
  if (t == kPrimeServer) return const [];
  final matches = t.isEmpty || kPrimeServer.startsWith(t) || bare(kPrimeServer).contains(bare(t));
  return matches ? const [kPrimeServer] : const [];
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _server = TextEditingController(text: api.server);
  final _user = TextEditingController(text: api.userName ?? '');
  final _pass = TextEditingController();
  final _serverFocus = FocusNode();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _server.dispose();
    _user.dispose();
    _pass.dispose();
    _serverFocus.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await api.login(_server.text, _user.text.trim(), _pass.text);
      // Same Jellyfin sign-in also opens Seerr, in the background.
      seerr.autoConnect(api.userName ?? _user.text.trim(), _pass.text);
      themeSync.refresh();
      if (!mounted) return;
      Navigator.pushReplacement(
          context, MaterialPageRoute(builder: (_) => const AppShell()));
    } catch (e) {
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _showPass = false;

  InputDecoration _field(String label, {String? hint, IconData? icon, Widget? suffix}) => InputDecoration(
        labelText: label,
        hintText: hint,
        prefixIcon: icon == null ? null : Icon(icon, size: 20),
        suffixIcon: suffix,
        filled: true,
        fillColor: Colors.white.withAlpha(14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: Colors.white.withAlpha(30)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: Colors.white.withAlpha(30)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: kAccent, width: 1.6),
        ),
      );

  @override
  Widget build(BuildContext context) {
    // the intro sits over the form, which stays laid out underneath
    return PrimeIntro(
      child: Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(0, -0.6),
            radius: 1.3,
            colors: [kAccent.withAlpha(46), kBg, Colors.black],
            stops: const [0.0, 0.55, 1.0],
          ),
        ),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Container(
                padding: const EdgeInsets.fromLTRB(32, 34, 32, 30),
                decoration: BoxDecoration(
                  color: Colors.white.withAlpha(12),
                  borderRadius: BorderRadius.circular(30),
                  border: Border.all(color: Colors.white.withAlpha(26)),
                  boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 50, offset: Offset(0, 24))],
                ),
                child: AutofillGroup(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(22),
                            boxShadow: [BoxShadow(color: kAccent.withAlpha(110), blurRadius: 36)],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(22),
                            child: Image.asset('assets/logo.png', width: 84, height: 84),
                          ),
                        ),
                      ),
                      const SizedBox(height: 22),
                      const Text(
                        'PR1ME PRIVATE SCREENING',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, letterSpacing: 4),
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'Curated movies & series, ready when you are.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 15, color: kText2),
                      ),
                      const SizedBox(height: 14),
                      Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: Colors.white.withAlpha(40)),
                          ),
                          child: const Text(
                            'Members only · Please do not share your account',
                            style: TextStyle(fontSize: 12, color: kText3),
                          ),
                        ),
                      ),
                      const SizedBox(height: 26),
                      Text('Sign in to your server', textAlign: TextAlign.center, style: T.titleM),
                      const SizedBox(height: 18),
                      RawAutocomplete<String>(
                        textEditingController: _server,
                        focusNode: _serverFocus,
                        optionsBuilder: (v) => serverSuggestions(v.text),
                        onSelected: (_) => FocusScope.of(context).nextFocus(),
                        fieldViewBuilder: (context, controller, focus, submit) => TextField(
                          controller: controller,
                          focusNode: focus,
                          keyboardType: TextInputType.url,
                          autocorrect: false,
                          decoration: _field('Server address',
                              hint: 'https://jellyfin.example.com', icon: Icons.dns_outlined),
                        ),
                        optionsViewBuilder: (context, select, options) => Align(
                          alignment: Alignment.topLeft,
                          child: Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Material(
                              color: kSurface2,
                              elevation: 8,
                              borderRadius: BorderRadius.circular(14),
                              clipBehavior: Clip.antiAlias,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 396),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    for (final o in options)
                                      ListTile(
                                        leading: ClipRRect(
                                          borderRadius: BorderRadius.circular(8),
                                          child: Image.asset('assets/logo.png', width: 32, height: 32),
                                        ),
                                        title: const Text('PR1ME server',
                                            style: TextStyle(fontWeight: FontWeight.w700)),
                                        subtitle: Text(o, style: const TextStyle(color: kText2)),
                                        onTap: () => select(o),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: _user,
                        autofillHints: const [AutofillHints.username],
                        autocorrect: false,
                        textInputAction: TextInputAction.next,
                        decoration: _field('User', icon: Icons.person_outline),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: _pass,
                        obscureText: !_showPass,
                        autofillHints: const [AutofillHints.password],
                        onSubmitted: (_) => _busy ? null : _login(),
                        decoration: _field(
                          'Password',
                          icon: Icons.lock_outline,
                          suffix: IconButton(
                            tooltip: _showPass ? 'Hide password' : 'Show password',
                            icon: Icon(_showPass ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                                size: 20),
                            onPressed: () => setState(() => _showPass = !_showPass),
                          ),
                        ),
                      ),
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 14),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.redAccent.withAlpha(28),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(children: [
                              const Icon(Icons.error_outline, size: 18, color: Colors.redAccent),
                              const SizedBox(width: 10),
                              Expanded(child: Text(_error!, style: const TextStyle(color: Colors.redAccent, fontSize: 13))),
                            ]),
                          ),
                        ),
                      const SizedBox(height: 22),
                      SizedBox(
                        height: 54,
                        child: FilledButton(
                          onPressed: _busy ? null : _login,
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: Colors.black,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                            textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                          ),
                          child: _busy
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.black))
                              : const Text('Sign In'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
    );
  }
}
