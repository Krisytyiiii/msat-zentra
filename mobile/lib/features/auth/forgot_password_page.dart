// Forgot-password flow for every mobile role: email → 6-digit code → new
// password. Mirrors the web `/login/reset` screens. The first step never says
// whether the address has a Zentra account.

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api_client.dart';
import '../../design/card_chrome.dart';
import '../../shared/user_messages.dart';
import 'auth_flow_ui.dart';

enum _ResetStep { email, code, password, done }

class ForgotPasswordPage extends ConsumerStatefulWidget {
  const ForgotPasswordPage({super.key});

  @override
  ConsumerState<ForgotPasswordPage> createState() => _ForgotPasswordPageState();
}

class _ForgotPasswordPageState extends ConsumerState<ForgotPasswordPage> {
  final _emailForm = GlobalKey<FormState>();
  final _codeForm = GlobalKey<FormState>();
  final _passwordForm = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _code = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  _ResetStep _step = _ResetStep.email;
  bool _busy = false;
  bool _showPassword = false;
  bool _showConfirm = false;
  String? _proofToken;
  String? _error;
  String? _notice;

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, Object?> body,
  ) async {
    final api = ref.read(apiClientProvider);
    try {
      final res = await api.dio.post(path, data: body);
      final data = res.data;
      return data is Map ? Map<String, dynamic>.from(data) : const {};
    } on DioException catch (e) {
      throw api.toApiException(e);
    }
  }

  Future<void> _sendCode({bool resend = false}) async {
    if (_busy || (!resend && !_emailForm.currentState!.validate())) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await _post('/api/auth/password/forgot', {'email': _email.text.trim()});
      if (!mounted) return;
      setState(() {
        _busy = false;
        _step = _ResetStep.code;
        _code.clear();
        _notice = resend
            ? 'A new code is on its way. Check your inbox and spam folder.'
            : 'If ${_email.text.trim().toLowerCase()} has a Zentra account, a 6-digit code is on its way. Check your inbox and spam folder.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = userMessage(e);
      });
    }
  }

  Future<void> _verifyCode() async {
    if (_busy || !_codeForm.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final result = await _post('/api/auth/password/verify', {
        'email': _email.text.trim(),
        'code': _code.text.trim(),
      });
      if (!mounted) return;
      setState(() {
        _busy = false;
        _proofToken = result['proofToken']?.toString();
        _step = _ResetStep.password;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = userMessage(e);
      });
    }
  }

  Future<void> _resetPassword() async {
    if (_busy || !_passwordForm.currentState!.validate()) return;
    final proof = _proofToken;
    if (proof == null || proof.isEmpty) {
      setState(() {
        _error = 'Your email verification expired. Start the reset again.';
        _step = _ResetStep.email;
      });
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await _post('/api/auth/password/reset', {
        'proofToken': proof,
        'password': _password.text,
      });
      if (!mounted) return;
      TextInput.finishAutofillContext();
      setState(() {
        _busy = false;
        _password.clear();
        _confirm.clear();
        _proofToken = null;
        _step = _ResetStep.done;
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
    switch (_step) {
      case _ResetStep.email:
        if (context.canPop()) {
          context.pop();
        } else {
          context.go('/login');
        }
      case _ResetStep.code:
        setState(() {
          _step = _ResetStep.email;
          _code.clear();
          _error = null;
          _notice = null;
        });
      case _ResetStep.password:
        setState(() {
          _step = _ResetStep.code;
          _password.clear();
          _confirm.clear();
          _error = null;
          _notice = null;
        });
      case _ResetStep.done:
        context.go('/login');
    }
  }

  @override
  Widget build(BuildContext context) {
    return AuthFlowScaffold(
      centerContent: true,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: _step == _ResetStep.done
              ? _donePanel(context)
              : ZBrandIdentityPanel(
                  padding: const EdgeInsets.all(18),
                  child: _formCard(context),
                ),
        ),
      ),
    );
  }

  Widget _formCard(BuildContext context) {
    return Form(
      key: switch (_step) {
        _ResetStep.email => _emailForm,
        _ResetStep.code => _codeForm,
        _ResetStep.password => _passwordForm,
        _ResetStep.done => null,
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AuthBrandHeader(
            backKey: const Key('forgot-back'),
            onBack: _busy ? null : _back,
          ),
          const SizedBox(height: 16),
          switch (_step) {
            _ResetStep.email => _emailStep(context),
            _ResetStep.code => _codeStep(context),
            _ResetStep.password => _passwordStep(context),
            _ResetStep.done => const SizedBox.shrink(),
          },
        ],
      ),
    );
  }

  Widget _emailStep(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Forgot password?', style: _titleStyle(theme, colors)),
        const SizedBox(height: 6),
        Text(
          'We’ll email a 6-digit code if the address has an account.',
          style: _bodyStyle(colors),
        ),
        const SizedBox(height: 14),
        const _FieldLabel(text: 'School email'),
        const SizedBox(height: 6),
        TextFormField(
          key: const Key('forgot-email'),
          controller: _email,
          enabled: !_busy,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.done,
          autofillHints: const [AutofillHints.email],
          autocorrect: false,
          decoration: const InputDecoration(hintText: 'name@msat.edu'),
          onFieldSubmitted: (_) => _sendCode(),
          validator: (value) {
            final email = value?.trim() ?? '';
            if (email.isEmpty) return 'Enter your school email.';
            if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
              return 'Enter a valid email address.';
            }
            return null;
          },
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          _banner(context, text: _error!, error: true),
        ],
        const SizedBox(height: 14),
        FilledButton(
          key: const Key('forgot-send'),
          onPressed: _busy ? null : _sendCode,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (_busy) ...[
                const AuthSpinner(size: 15),
                const SizedBox(width: 9),
              ],
              Text(_busy ? 'Sending code…' : 'Send reset code'),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _backToSignIn(context),
      ],
    );
  }

  Widget _codeStep(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const AuthEyebrow(text: 'Step 2 of 3'),
        const SizedBox(height: 8),
        Text('Enter the code', style: _titleStyle(theme, colors)),
        const SizedBox(height: 6),
        Text(
          'Type the 6-digit code sent to ${_email.text.trim().toLowerCase()}.',
          style: _bodyStyle(colors),
        ),
        const SizedBox(height: 14),
        const _FieldLabel(text: 'Verification code'),
        const SizedBox(height: 6),
        TextFormField(
          key: const Key('forgot-code'),
          controller: _code,
          enabled: !_busy,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.done,
          autofillHints: const [AutofillHints.oneTimeCode],
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          maxLength: 6,
          decoration: const InputDecoration(
            hintText: '000000',
            counterText: '',
          ),
          onFieldSubmitted: (_) => _verifyCode(),
          validator: (value) {
            if ((value ?? '').trim().length != 6) {
              return 'Enter the 6-digit code from the email.';
            }
            return null;
          },
        ),
        const SizedBox(height: 2),
        Text(
          'The code expires in 10 minutes.',
          style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant),
        ),
        if (_notice != null) ...[
          const SizedBox(height: 12),
          _banner(context, text: _notice!, error: false),
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          _banner(context, text: _error!, error: true),
        ],
        const SizedBox(height: 14),
        FilledButton(
          key: const Key('forgot-verify'),
          onPressed: _busy ? null : _verifyCode,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (_busy) ...[
                const AuthSpinner(size: 15),
                const SizedBox(width: 9),
              ],
              Text(_busy ? 'Verifying…' : 'Verify code'),
            ],
          ),
        ),
        const SizedBox(height: 4),
        TextButton(
          key: const Key('forgot-resend'),
          onPressed: _busy ? null : () => _sendCode(resend: true),
          child: const Text('Resend code'),
        ),
        Center(
          child: TextButton(
            onPressed: _busy
                ? null
                : () => setState(() {
                    _step = _ResetStep.email;
                    _code.clear();
                    _error = null;
                    _notice = null;
                  }),
            child: const Text('Change email'),
          ),
        ),
      ],
    );
  }

  Widget _passwordStep(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const AuthEyebrow(text: 'Step 3 of 3'),
        const SizedBox(height: 8),
        Text('Choose a new password', style: _titleStyle(theme, colors)),
        const SizedBox(height: 6),
        Text(
          'At least 8 characters. Other devices will be signed out.',
          style: _bodyStyle(colors),
        ),
        const SizedBox(height: 14),
        const _FieldLabel(text: 'New password'),
        const SizedBox(height: 6),
        TextFormField(
          key: const Key('forgot-password'),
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
              onPressed: () => setState(() => _showPassword = !_showPassword),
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
              return 'Enter a new password.';
            }
            if (value.length < 8) {
              return 'Use at least 8 characters.';
            }
            return null;
          },
        ),
        const SizedBox(height: 14),
        const _FieldLabel(text: 'Retype new password'),
        const SizedBox(height: 6),
        TextFormField(
          key: const Key('forgot-confirm'),
          controller: _confirm,
          enabled: !_busy,
          obscureText: !_showConfirm,
          autocorrect: false,
          enableSuggestions: false,
          autofillHints: const [AutofillHints.newPassword],
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(
            hintText: 'Repeat your new password',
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
          onFieldSubmitted: (_) => _resetPassword(),
          validator: (value) {
            if (value == null || value.isEmpty) {
              return 'Repeat your new password.';
            }
            if (value != _password.text) {
              return 'The two passwords do not match.';
            }
            return null;
          },
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          _banner(context, text: _error!, error: true),
        ],
        const SizedBox(height: 14),
        FilledButton(
          key: const Key('forgot-reset'),
          onPressed: _busy ? null : _resetPassword,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (_busy) ...[
                const AuthSpinner(size: 15),
                const SizedBox(width: 9),
              ],
              Text(_busy ? 'Saving…' : 'Update password'),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _backToSignIn(context),
      ],
    );
  }

  Widget _donePanel(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      key: const Key('forgot-done'),
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border.all(color: colors.outline),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Center(
            child: Container(
              width: 56,
              height: 56,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: colors.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(17),
                border: Border.all(
                  color: colors.primary.withValues(alpha: 0.24),
                ),
              ),
              child: Icon(
                Icons.check_circle_outline,
                size: 26,
                color: colors.primary,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Password updated',
            textAlign: TextAlign.center,
            style: _titleStyle(theme, colors),
          ),
          const SizedBox(height: 8),
          Text(
            'You can now sign in with your new password. Other devices were signed out.',
            textAlign: TextAlign.center,
            style: _bodyStyle(colors),
          ),
          const SizedBox(height: 14),
          FilledButton(
            key: const Key('forgot-done-signin'),
            onPressed: () => context.go('/login'),
            child: const Text('Back to sign in'),
          ),
        ],
      ),
    );
  }

  Widget _backToSignIn(BuildContext context) => Center(
    child: TextButton(
      onPressed: _busy ? null : () => context.go('/login'),
      child: const Text('Back to sign in'),
    ),
  );

  Widget _banner(
    BuildContext context, {
    required String text,
    required bool error,
  }) {
    final colors = Theme.of(context).colorScheme;
    final color = error ? colors.error : colors.primary;
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.09),
          border: Border.all(color: color.withValues(alpha: 0.3)),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              error ? Icons.error_outline : Icons.info_outline,
              size: 15,
              color: color,
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Text(text, style: TextStyle(color: color, fontSize: 12)),
            ),
          ],
        ),
      ),
    );
  }

  TextStyle? _titleStyle(ThemeData theme, ColorScheme colors) =>
      theme.textTheme.headlineSmall?.copyWith(
        fontSize: 24,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.6,
        color: colors.onSurface,
      );

  TextStyle _bodyStyle(ColorScheme colors) =>
      TextStyle(color: colors.onSurfaceVariant, fontSize: 13, height: 1.45);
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
