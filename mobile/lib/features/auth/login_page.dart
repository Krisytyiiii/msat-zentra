// Workspace-matched sign-in: same desk palette, hairline borders and controls
// the signed-in shells use (Light/Dark/System), with a compact editorial layout.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/session.dart';
import '../../design/brand.dart';
import '../../design/card_chrome.dart';
import '../../shared/user_messages.dart';
import 'auth_flow_ui.dart';
import 'google_auth.dart';
import 'google_auth_button.dart';
import 'legal_page.dart';

class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key});
  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  final _email = TextEditingController();
  final _pass = TextEditingController();
  final _form = GlobalKey<FormState>();
  final _passwordFocus = FocusNode();
  bool _busy = false;
  bool _googleBusy = false;
  bool _showPassword = false;
  String? _error;
  String? _notice;
  StreamSubscription<GoogleAuthResult>? _googleSub;

  bool get _working => _busy;

  @override
  void initState() {
    super.initState();
    final google = ref.read(googleAuthServiceProvider);
    _googleSub = google.results.listen(_handleGoogleResult);
    // A deep link can complete before the page subscribes (cold start).
    final buffered = google.consumeBufferedResult();
    if (buffered != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _handleGoogleResult(buffered);
      });
    }
  }

  @override
  void dispose() {
    _googleSub?.cancel();
    _email.dispose();
    _pass.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_working || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final ok = await ref
          .read(authProvider.notifier)
          .login(email: _email.text.trim(), password: _pass.text);
      if (!mounted) return;
      if (ok) {
        TextInput.finishAutofillContext();
        context.go(mobileLoginDestination(ref.read(authProvider).role));
      } else {
        setState(() => _error = ref.read(authProvider).error);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not sign in. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _googleSignIn() async {
    if (_working) return;
    setState(() {
      _busy = true;
      _googleBusy = true;
      _error = null;
      _notice = null;
    });
    try {
      await ref.read(googleAuthServiceProvider).startSignIn();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _googleBusy = false;
        _error = e is GoogleAuthException ? e.message : userMessage(e);
      });
    }
  }

  Future<void> _handleGoogleResult(GoogleAuthResult result) async {
    // The login page stays mounted underneath a pushed sign-up page; only the
    // current route owns the OAuth result so a sign-up is never handled twice.
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    // A live result is also buffered for cold starts; clear it so a page pushed
    // afterwards (for example the sign-up screen) cannot replay it.
    ref.read(googleAuthServiceProvider).consumeBufferedResult();
    switch (result.status) {
      case GoogleAuthStatus.active:
        final ok = await ref
            .read(authProvider.notifier)
            .adoptGoogleSession(
              accessToken: result.accessToken!,
              role: result.role!,
              refreshToken: result.refreshToken,
            );
        if (!mounted) return;
        if (ok) {
          TextInput.finishAutofillContext();
          context.go(mobileLoginDestination(result.role));
        } else {
          setState(() {
            _busy = false;
            _googleBusy = false;
            _error =
                ref.read(authProvider).error ??
                'We couldn’t complete your sign-in. Please try again.';
          });
        }
      case GoogleAuthStatus.pending:
        setState(() {
          _busy = false;
          _googleBusy = false;
          _notice = 'Your account is waiting for school approval. Sign in with Google once the school office has approved it.';
        });
      case GoogleAuthStatus.noAccount:
        setState(() {
          _busy = false;
          _googleBusy = false;
        });
        context.push('/register?reason=no-account');
      case GoogleAuthStatus.needsProfile:
        setState(() {
          _busy = false;
          _googleBusy = false;
        });
        if (result.role == 'student') {
          context.push('/register/complete');
        } else {
          setState(() {
            _notice = 'Finish your teacher sign-up on the web app, then sign in here with Google.';
          });
        }
      case GoogleAuthStatus.cancelled:
        setState(() {
          _busy = false;
          _googleBusy = false;
        });
      case GoogleAuthStatus.error:
        setState(() {
          _busy = false;
          _googleBusy = false;
          _error = result.message ?? defaultUserError;
        });
    }
  }

  Future<void> _cancelGoogle() async {
    await ref.read(googleAuthServiceProvider).cancel();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _googleBusy = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AuthFlowScaffold(
      centerContent: true,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 760;
          if (!wide) {
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: _formCard(context, showLogo: true),
              ),
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(flex: 5, child: _brandPanel(context)),
              const SizedBox(width: 44),
              Container(
                width: 1,
                height: 236,
                color: Theme.of(context).colorScheme.outline,
              ),
              const SizedBox(width: 44),
              Expanded(
                flex: 4,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 360),
                  child: _formCard(context, showLogo: false),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _formCard(BuildContext context, {required bool showLogo}) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final buttonForeground =
        theme.filledButtonTheme.style?.foregroundColor?.resolve(
          const <WidgetState>{},
        ) ??
        colors.onPrimary;
    return ZBrandIdentityPanel(
      padding: const EdgeInsets.all(18),
      child: AutofillGroup(
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (showLogo) ...[
                Row(
                  children: [
                    const ZLogo(size: 30, radius: 8),
                    const SizedBox(width: 9),
                    Text(
                      'Zentra',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
              ],
              Text(
                'Welcome back',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.6,
                  color: colors.onSurface,
                ),
              ),
              const SizedBox(height: 16),
              const _FieldLabel(text: 'School email'),
              const SizedBox(height: 6),
              TextFormField(
                key: const Key('login-email'),
                controller: _email,
                enabled: !_working,
                decoration: const InputDecoration(hintText: 'name@msat.edu'),
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                autofillHints: const [AutofillHints.username],
                autocorrect: false,
                onFieldSubmitted: (_) => _passwordFocus.requestFocus(),
                validator: (value) {
                  final email = value?.trim() ?? '';
                  if (email.isEmpty) {
                    return 'Enter your school email.';
                  }
                  if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
                    return 'Enter a valid email address.';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 14),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const _FieldLabel(text: 'Password'),
                  const Spacer(),
                  TextButton(
                    key: const Key('login-forgot-password'),
                    onPressed: _working
                        ? null
                        : () => context.push('/login/reset'),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                    ),
                    child: const Text(
                      'Forgot password?',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              TextFormField(
                key: const Key('login-password'),
                controller: _pass,
                focusNode: _passwordFocus,
                enabled: !_working,
                decoration: InputDecoration(
                  hintText: 'Enter your password',
                  suffixIcon: IconButton(
                    tooltip: _showPassword ? 'Hide password' : 'Show password',
                    onPressed: () =>
                        setState(() => _showPassword = !_showPassword),
                    icon: Icon(
                      _showPassword
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      size: 18,
                    ),
                    color: colors.onSurfaceVariant,
                  ),
                ),
                obscureText: !_showPassword,
                autocorrect: false,
                enableSuggestions: false,
                autofillHints: const [AutofillHints.password],
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) => _submit(),
                validator: (value) => value == null || value.isEmpty
                    ? 'Enter your password.'
                    : null,
              ),
              if (_notice != null) ...[
                const SizedBox(height: 12),
                Semantics(
                  liveRegion: true,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: colors.primary.withValues(alpha: 0.09),
                      border: Border.all(
                        color: colors.primary.withValues(alpha: 0.3),
                      ),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.info_outline,
                          size: 15,
                          color: colors.primary,
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            _notice!,
                            style: TextStyle(
                              color: colors.primary,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Semantics(
                  liveRegion: true,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: colors.error.withValues(alpha: 0.09),
                      border: Border.all(
                        color: colors.error.withValues(alpha: 0.3),
                      ),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.error_outline,
                          size: 15,
                          color: colors.error,
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            _error!,
                            style: TextStyle(color: colors.error, fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              FilledButton(
                onPressed: _working ? null : _submit,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (_busy) ...[
                      AuthSpinner(size: 15, color: buttonForeground),
                      const SizedBox(width: 9),
                    ],
                    Text(_busy ? 'Signing in…' : 'Sign in'),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: Divider(color: colors.outline)),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Text(
                      'OR',
                      style: TextStyle(
                        fontSize: 10,
                        color: colors.onSurfaceVariant,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ),
                  Expanded(child: Divider(color: colors.outline)),
                ],
              ),
              const SizedBox(height: 12),
              GoogleAuthButton(
                label: 'Sign in with Google',
                busy: _googleBusy,
                onPressed: _working ? null : _googleSignIn,
              ),
              if (_googleBusy)
                Center(
                  child: TextButton(
                    onPressed: _cancelGoogle,
                    child: const Text('Cancel Google sign-in'),
                  ),
                ),
              const SizedBox(height: 4),
              Center(
                child: TextButton(
                  onPressed: _working ? null : () => context.push('/register'),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  child: const Text('Create an account'),
                ),
              ),
              const SizedBox(height: 12),
              Divider(height: 1, color: colors.outline),
              const SizedBox(height: 10),
              LegalConsentLine(
                onTerms: () => context.push('/legal/terms'),
                onPrivacy: () => context.push('/legal/privacy'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _brandPanel(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const ZLogo(size: 44, radius: 11),
          const SizedBox(height: 22),
          Text(
            'Your school workspace',
            style: theme.textTheme.headlineSmall?.copyWith(
              fontSize: 30,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.9,
              height: 1.15,
              color: colors.onSurface,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Sign in to open the classes, records, and updates linked to your account.',
            style: TextStyle(
              color: colors.onSurfaceVariant,
              fontSize: 14,
              height: 1.55,
            ),
          ),
          const SizedBox(height: 26),
          Text(
            'MATI SCHOOL OF ARTS AND TRADES',
            style: TextStyle(
              color: colors.onSurfaceVariant,
              fontSize: 10,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.9,
            ),
          ),
        ],
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: Theme.of(context).textTheme.labelLarge
        ?.copyWith(fontSize: 12, fontWeight: FontWeight.w600),
  );
}
