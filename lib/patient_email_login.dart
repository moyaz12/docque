import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'main_navigation_screen.dart';
import 'session_preferences.dart';
import 'review_demo_screen.dart';

/// Firebase authenticates provisioned accounts, including the App Review patient.
class PatientEmailLogin extends StatefulWidget {
  const PatientEmailLogin({super.key});
  @override
  State<PatientEmailLogin> createState() => _PatientEmailLoginState();
}

class _PatientEmailLoginState extends State<PatientEmailLogin> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  Future<void> _login() async {
    if (_busy || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() { _busy = true; _error = null; });
    try {
      final auth = FirebaseAuth.instance;
      final result = await auth.signInWithEmailAndPassword(email: _email.text.trim(), password: _password.text);
      final phone = result.user?.phoneNumber;
      if (phone == null &&
          result.user!.providerData.any((provider) => provider.providerId == 'password')) {
        final prefs = await SharedPreferences.getInstance();
        await clearPatientPreferences(prefs);
        if (!mounted) return;
        Navigator.pushAndRemoveUntil(context, MaterialPageRoute(
          builder: (_) => const ReviewDemoScreen(),
        ), (_) => false);
        return;
      }
      if (phone == null || !RegExp(r'^\+91[0-9]{10}$').hasMatch(phone)) {
        await auth.signOut();
        if (mounted) setState(() => _error = 'This account needs a linked Indian phone number. Contact DocQue support, or use phone sign-in.');
        return;
      }
      // Refresh claims so server appointment ownership uses the linked number.
      await result.user!.getIdToken(true);
      final prefs = await SharedPreferences.getInstance();
      await clearPatientPreferences(prefs);
      await prefs.setString('loggedInPhone', phone.substring(3));
      if (!mounted) return;
      Navigator.pushAndRemoveUntil(context, MaterialPageRoute(
        settings: const RouteSettings(name: '/home'),
        builder: (_) => MainNavigationScreen(phone: phone.substring(3)),
      ), (_) => false);
    } on FirebaseAuthException catch (error) {
      if (!mounted) return;
      setState(() => _error = switch (error.code) {
        'network-request-failed' => 'Check your internet connection and try again.',
        'too-many-requests' => 'Too many attempts. Please wait and try again.',
        'operation-not-allowed' => 'Email sign-in is unavailable. Contact DocQue support.',
        'user-disabled' => 'This account is disabled. Contact DocQue support.',
        _ => 'Could not sign in. Check your email and password.',
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not finish signing in. Please try again.');
    } finally { if (mounted) setState(() => _busy = false); }
  }

  @override
  void dispose() { _email.dispose(); _password.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => PopScope(canPop: !_busy, child: Scaffold(
    appBar: AppBar(title: const Text('Sign in with email')),
    body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 480),
      child: SingleChildScrollView(padding: const EdgeInsets.all(24), child: AutofillGroup(child: Form(
        key: _form, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Icon(Icons.account_circle_outlined, size: 56, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: 20), Text('Welcome to DocQue', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8), const Text('Use the email and password linked to your patient account.', textAlign: TextAlign.center),
          const SizedBox(height: 28),
          TextFormField(controller: _email, enabled: !_busy, keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.username], textInputAction: TextInputAction.next,
            decoration: const InputDecoration(labelText: 'Email', prefixIcon: Icon(Icons.email_outlined)),
            validator: (value) => value == null || !value.trim().contains('@') ? 'Enter your email address' : null),
          const SizedBox(height: 16),
          TextFormField(controller: _password, enabled: !_busy, obscureText: _obscure,
            enableSuggestions: false, autocorrect: false, autofillHints: const [AutofillHints.password],
            textInputAction: TextInputAction.done, onFieldSubmitted: (_) => _login(),
            decoration: InputDecoration(labelText: 'Password', prefixIcon: const Icon(Icons.lock_outline),
              suffixIcon: IconButton(tooltip: _obscure ? 'Show password' : 'Hide password',
                onPressed: () => setState(() => _obscure = !_obscure), icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined))),
            validator: (value) => value == null || value.isEmpty ? 'Enter your password' : null),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 16), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
          const SizedBox(height: 24),
          FilledButton(onPressed: _busy ? null : _login, child: _busy
            ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Sign in')),
        ]),
      ))),
    ))),
  ));
}
