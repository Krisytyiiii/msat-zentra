// Email + password sign-up for the mobile app: student or parent/guardian.
//
// Mirrors the web `/register/parent` form and the student route's details step:
// the account is created as pending and the administrator reviews it before the
// account can sign in. Google remains the other way to request an account.

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api_client.dart';
import '../../design/card_chrome.dart';
import '../../shared/user_messages.dart';
import 'auth_flow_ui.dart';

class RegisterEmailPage extends ConsumerStatefulWidget {
  const RegisterEmailPage({super.key, required this.role});

  /// `student` or `parent`. Mobile self-registration never creates staff.
  final String role;

  @override
  ConsumerState<RegisterEmailPage> createState() => _RegisterEmailPageState();
}

class _RegisterEmailPageState extends ConsumerState<RegisterEmailPage> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  final _contact = TextEditingController();
  final _lrn = TextEditingController();
  bool _busy = false;
  bool _submitted = false;
  bool _showPassword = false;
  bool _showConfirm = false;
  String? _error;

  bool get _isStudent => widget.role == 'student';

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _confirm.dispose();
    _contact.dispose();
    _lrn.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    final api = ref.read(apiClientProvider);
    try {
      await api.dio.post(
        '/api/auth/register/${_isStudent ? 'student' : 'parent'}',
        data: {
          'email': _email.text.trim(),
          'password': _password.text,
          'fullName': _name.text.trim(),
          'role': _isStudent ? 'student' : 'parent',
          if (_contact.text.trim().isNotEmpty)
            'contactNumber': _contact.text.trim(),
          if (_isStudent) 'lrn': _lrn.text.trim(),
        },
      );
      if (!mounted) return;
      TextInput.finishAutofillContext();
      setState(() {
        _busy = false;
        _submitted = true;
      });
    } on DioException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = userMessage(api.toApiException(e));
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = userMessage(e);
      });
    }
  }

  void _back() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/register');
    }
  }

  @override
  Widget build(BuildContext context) {
    return AuthFlowScaffold(
      centerContent: true,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: _submitted
              ? _pendingPanel()
              : ZBrandIdentityPanel(
                  padding: const EdgeInsets.all(18),
                  child: _formCard(context),
                ),
        ),
      ),
    );
  }

  Widget _pendingPanel() => AuthPendingPanel(
    key: const Key('register-email-submitted'),
    title: 'Request received',
    message: _isStudent
        ? 'Your student account is waiting for school approval. Once it is approved, sign in with the email and password you just chose.'
        : 'Your parent/guardian account is waiting for school approval. Once it is approved, sign in with the email and password you just chose.',
    steps: [
      AuthPendingStep(
        title: 'The school receives your request',
        detail: _isStudent
            ? 'Your LRN is checked against the school’s learner records.'
            : 'Your account joins the school office review queue.',
      ),
      const AuthPendingStep(
        title: 'Your details are checked',
        detail:
            'The school verifies your request before activating the account.',
      ),
      const AuthPendingStep(
        title: 'You sign in with email',
        detail: 'Use the same email address and password you signed up with.',
      ),
    ],
    onAction: () => context.go('/login'),
  );

  Widget _formCard(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return AutofillGroup(
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            AuthBrandHeader(
              backKey: const Key('register-email-back'),
              onBack: _busy ? null : _back,
            ),
            const SizedBox(height: 16),
            Text(
              'Sign up with email',
              style: theme.textTheme.headlineSmall?.copyWith(
                fontSize: 24,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.6,
                color: colors.onSurface,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              _isStudent ? 'Student account' : 'Parent/guardian account',
              style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
            ),
            const SizedBox(height: 10),
            const _FieldLabel(text: 'Full name'),
            const SizedBox(height: 4),
            TextFormField(
              key: const Key('register-email-name'),
              controller: _name,
              enabled: !_busy,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.name],
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(hintText: 'Juan Dela Cruz'),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Enter your full name.'
                  : null,
            ),
            const SizedBox(height: 10),
            const _FieldLabel(text: 'School email'),
            const SizedBox(height: 4),
            TextFormField(
              key: const Key('register-email-address'),
              controller: _email,
              enabled: !_busy,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.email],
              autocorrect: false,
              decoration: const InputDecoration(hintText: 'name@msat.edu'),
              validator: (value) {
                final email = value?.trim() ?? '';
                if (email.isEmpty) return 'Enter your school email.';
                if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
                  return 'Enter a valid email address.';
                }
                return null;
              },
            ),
            if (_isStudent) ...[
              const SizedBox(height: 10),
              const _FieldLabel(text: 'LRN'),
              const SizedBox(height: 4),
              TextFormField(
                key: const Key('register-email-lrn'),
                controller: _lrn,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(hintText: '12-digit LRN'),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Enter your LRN.'
                    : null,
              ),
            ],
            const SizedBox(height: 10),
            const _FieldLabel(text: 'Password'),
            const SizedBox(height: 4),
            TextFormField(
              key: const Key('register-email-password'),
              controller: _password,
              enabled: !_busy,
              obscureText: !_showPassword,
              autocorrect: false,
              enableSuggestions: false,
              autofillHints: const [AutofillHints.newPassword],
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                hintText: 'At least 8 characters',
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
              validator: (value) {
                if (value == null || value.isEmpty) {
                  return 'Enter a password.';
                }
                if (value.length < 8) {
                  return 'Use at least 8 characters.';
                }
                return null;
              },
            ),
            const SizedBox(height: 10),
            const _FieldLabel(text: 'Confirm password'),
            const SizedBox(height: 4),
            TextFormField(
              key: const Key('register-email-confirm'),
              controller: _confirm,
              enabled: !_busy,
              obscureText: !_showConfirm,
              autocorrect: false,
              enableSuggestions: false,
              autofillHints: const [AutofillHints.newPassword],
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                hintText: 'Repeat your password',
                suffixIcon: IconButton(
                  tooltip: _showConfirm ? 'Hide password' : 'Show password',
                  onPressed: () => setState(() => _showConfirm = !_showConfirm),
                  icon: Icon(
                    _showConfirm
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    size: 18,
                  ),
                  color: colors.onSurfaceVariant,
                ),
              ),
              validator: (value) {
                if (value == null || value.isEmpty) {
                  return 'Repeat your password.';
                }
                if (value != _password.text) {
                  return 'The two passwords do not match.';
                }
                return null;
              },
            ),
            const SizedBox(height: 10),
            const _FieldLabel(text: 'Contact number'),
            const SizedBox(height: 4),
            TextFormField(
              key: const Key('register-email-contact'),
              controller: _contact,
              enabled: !_busy,
              keyboardType: TextInputType.phone,
              textInputAction: TextInputAction.done,
              autofillHints: const [AutofillHints.telephoneNumber],
              decoration: const InputDecoration(
                hintText: '09XXXXXXXXX (optional)',
              ),
              onFieldSubmitted: (_) => _submit(),
              validator: (value) {
                final digits = (value ?? '').replaceAll(RegExp(r'[\s-]'), '');
                if (digits.isNotEmpty &&
                    !RegExp(r'^(?:\+63|0)9\d{9}$').hasMatch(digits)) {
                  return 'Enter a valid Philippine mobile number.';
                }
                return null;
              },
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              _errorBox(context, _error!),
            ],
            const SizedBox(height: 14),
            FilledButton(
              key: const Key('register-email-submit'),
              onPressed: _busy ? null : _submit,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (_busy) ...[
                    const AuthSpinner(size: 15),
                    const SizedBox(width: 9),
                  ],
                  Text(_busy ? 'Creating account…' : 'Create account'),
                ],
              ),
            ),
            const SizedBox(height: 10),
            AuthSignInPrompt(
              onPressed: _busy ? null : () => context.go('/login'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _errorBox(BuildContext context, String text) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: colors.error.withValues(alpha: 0.09),
          border: Border.all(color: colors.error.withValues(alpha: 0.3)),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.error_outline, size: 15, color: colors.error),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                text,
                style: TextStyle(color: colors.error, fontSize: 12),
              ),
            ),
          ],
        ),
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
