// Second half of a Google student sign-up: the account exists but stays
// pending until the LRN is supplied. Mirrors the web `/register/complete`
// page, using the mobile Google token obtained by the callback.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../shared/back_button.dart';
import '../../shared/user_messages.dart';
import 'auth_flow_ui.dart';
import 'google_auth.dart';

class RegisterCompletePage extends ConsumerStatefulWidget {
  const RegisterCompletePage({super.key});

  @override
  ConsumerState<RegisterCompletePage> createState() =>
      _RegisterCompletePageState();
}

class _RegisterCompletePageState extends ConsumerState<RegisterCompletePage> {
  final _form = GlobalKey<FormState>();
  final _lrn = TextEditingController();
  final _contact = TextEditingController();
  bool _busy = false;
  bool _submitted = false;
  bool _expired = false;
  String? _error;

  @override
  void dispose() {
    _lrn.dispose();
    _contact.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _expired = false;
    });
    try {
      await ref
          .read(googleAuthServiceProvider)
          .completeStudentSignup(
            lrn: _lrn.text,
            contactNumber: _contact.text,
          );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _submitted = true;
      });
    } catch (e) {
      if (!mounted) return;
      final message = e is GoogleAuthException
          ? e.message
          : userMessage(e);
      setState(() {
        _busy = false;
        _error = message;
        _expired = message.toLowerCase().contains('expired');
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
          child: _submitted ? _submittedCard(context) : _formCard(context),
        ),
      ),
    );
  }

  Widget _formCard(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: ZBackButton(
              key: const Key('register-complete-back'),
              onPressed: _busy ? null : _back,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'One more step',
            style: theme.textTheme.headlineSmall?.copyWith(
              fontSize: 24,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.6,
              color: colors.onSurface,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Add your LRN so the registrar can match your Google account to your school record.',
            style: TextStyle(
              color: colors.onSurfaceVariant,
              fontSize: 13,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 20),
          Text(
            'LRN (Learner Reference Number)',
            style: theme.textTheme.labelLarge?.copyWith(
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          TextFormField(
            key: const Key('register-lrn'),
            controller: _lrn,
            enabled: !_busy,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              hintText: '12-digit LRN, e.g. 209123456789',
            ),
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Enter your LRN.'
                : null,
          ),
          const SizedBox(height: 6),
          Text(
            'Must match an official student record. The registrar verifies it before approval.',
            style: TextStyle(
              fontSize: 11,
              height: 1.4,
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Contact number (optional)',
            style: theme.textTheme.labelLarge?.copyWith(
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          TextFormField(
            key: const Key('register-contact'),
            controller: _contact,
            enabled: !_busy,
            keyboardType: TextInputType.phone,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(hintText: '09XXXXXXXXX'),
            onFieldSubmitted: (_) => _submit(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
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
                  Icon(Icons.error_outline, size: 15, color: colors.error),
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
          ],
          const SizedBox(height: 20),
          FilledButton(
            key: const Key('register-finish'),
            onPressed: _busy ? null : _submit,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (_busy) ...[
                  AuthSpinner(size: 15, color: colors.onPrimary),
                  const SizedBox(width: 9),
                ],
                Text(_busy ? 'Submitting…' : 'Finish sign up'),
              ],
            ),
          ),
          if (_expired) ...[
            const SizedBox(height: 8),
            TextButton(
              onPressed: _busy ? null : () => context.go('/register'),
              child: const Text('Start again'),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Already approved?',
                style: TextStyle(
                  fontSize: 12,
                  color: colors.onSurfaceVariant,
                ),
              ),
              TextButton(
                onPressed: _busy ? null : () => context.go('/login'),
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
                child: const Text('Sign in'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _submittedCard(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      key: const Key('register-complete-submitted'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Center(
          child: Container(
            width: 54,
            height: 54,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: colors.primary.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.mark_email_read_outlined, color: colors.primary),
          ),
        ),
        const SizedBox(height: 18),
        Text(
          'Request submitted',
          textAlign: TextAlign.center,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: colors.onSurface,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Your account is pending registrar approval. You can sign in with Google once it has been approved.',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: colors.onSurfaceVariant,
            fontSize: 13,
            height: 1.5,
          ),
        ),
        const SizedBox(height: 22),
        FilledButton(
          onPressed: () => context.go('/login'),
          child: const Text('Back to sign in'),
        ),
      ],
    );
  }
}
