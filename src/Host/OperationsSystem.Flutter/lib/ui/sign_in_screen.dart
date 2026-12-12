import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/session.dart';

class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key, required this.session});

  final OperationsSession session;

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  bool _busy = false;
  bool _hidePassword = true;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (widget.session.needsCode) {
        await widget.session.verifyCode(_code.text.trim());
        if (mounted) _code.clear();
      } else {
        await widget.session.signIn(_email.text.trim(), _password.text);
        if (mounted) _password.clear();
      }
      if (mounted && widget.session.isSignedIn) _email.clear();
    } on OperationsException catch (failure) {
      if (mounted) setState(() => _error = failure.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _cancelCode() {
    _code.clear();
    setState(() => _error = null);
    widget.session.cancelChallenge();
  }

  @override
  Widget build(BuildContext context) {
    final needsCode = widget.session.needsCode;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    String label(String english) => _signInLabel(context, english);
    final guidance = [
      if (needsCode)
        label('Enter a code from your authenticator app or a recovery code.'),
      if (widget.session.passwordChanged)
        label(
          'Password updated. Sign in again with your new password. Your saved work is still on this device.',
        ),
    ];
    return Scaffold(
      body: Form(
        key: _form,
        child: SignInLayout(
          title: label(needsCode ? 'Verify your sign-in' : 'Sign in'),
          lead: guidance.isEmpty ? null : guidance.join('\n\n'),
          children: [
            if (needsCode)
              _FieldLabel(
                label: label('Authenticator or recovery code'),
                child: TextFormField(
                  key: const ValueKey('mfa-code'),
                  controller: _code,
                  enabled: !_busy,
                  autocorrect: false,
                  enableSuggestions: false,
                  textInputAction: TextInputAction.done,
                  autofillHints: const [AutofillHints.oneTimeCode],
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.shield_outlined),
                  ),
                  validator: (text) => text == null || text.trim().isEmpty
                      ? label('Enter a code.')
                      : null,
                  onFieldSubmitted: (_) => _submit(),
                ),
              )
            else ...[
              _FieldLabel(
                label: label('Email'),
                child: TextFormField(
                  key: const ValueKey('email'),
                  controller: _email,
                  enabled: !_busy,
                  autocorrect: false,
                  enableSuggestions: false,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                  autofillHints: const [AutofillHints.username],
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.mail_outline),
                  ),
                  validator: (text) => text == null || text.trim().isEmpty
                      ? label('Enter your email.')
                      : null,
                ),
              ),
              _FieldLabel(
                label: label('Password'),
                child: TextFormField(
                  key: const ValueKey('password'),
                  controller: _password,
                  enabled: !_busy,
                  obscureText: _hidePassword,
                  autocorrect: false,
                  enableSuggestions: false,
                  smartDashesType: SmartDashesType.disabled,
                  smartQuotesType: SmartQuotesType.disabled,
                  textInputAction: TextInputAction.done,
                  autofillHints: const [AutofillHints.password],
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.lock_outline),
                    suffixIcon: IconButton(
                      tooltip: label(
                        _hidePassword ? 'Show password' : 'Hide password',
                      ),
                      icon: Icon(
                        _hidePassword
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                      onPressed: _busy
                          ? null
                          : () =>
                                setState(() => _hidePassword = !_hidePassword),
                    ),
                  ),
                  validator: (text) => text == null || text.isEmpty
                      ? label('Enter your password.')
                      : null,
                  onFieldSubmitted: (_) => _submit(),
                ),
              ),
            ],
            if (_error case final error?)
              Semantics(
                liveRegion: true,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.errorContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.error_outline,
                          size: 19,
                          color: colors.onErrorContainer,
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            error,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.onErrorContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            FilledButton(
              onPressed: _busy ? null : _submit,
              child: Text(
                label(
                  _busy
                      ? 'Please wait…'
                      : needsCode
                      ? 'Verify and sign in'
                      : 'Sign in',
                ),
              ),
            ),
            if (needsCode)
              TextButton(
                onPressed: _busy ? null : _cancelCode,
                child: Text(label('Back to sign-in')),
              ),
          ],
        ),
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: Text(label, style: Theme.of(context).textTheme.titleSmall),
        ),
        const SizedBox(height: 6),
        Semantics(label: label, child: child),
      ],
    );
  }
}

class SignInLayout extends StatelessWidget {
  const SignInLayout({
    super.key,
    required this.title,
    required this.children,
    this.lead,
  });

  final String title;
  final String? lead;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final canvas = dark ? const Color(0xFF191819) : const Color(0xFFFAF8F5);
    final field = dark ? const Color(0xFF242224) : Colors.white;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(13),
      borderSide: BorderSide(
        color: dark ? const Color(0xFF716D72) : const Color(0xFF939097),
      ),
    );
    final formTheme = theme.copyWith(
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: field,
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: BorderSide(color: colors.primary, width: 2),
        ),
        prefixIconColor: colors.onSurfaceVariant,
        suffixIconColor: colors.onSurfaceVariant,
        contentPadding: const EdgeInsetsDirectional.fromSTEB(16, 18, 14, 18),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: colors.primary,
          foregroundColor: colors.onPrimary,
          minimumSize: const Size(64, 54),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
          ),
        ),
      ),
    );

    final form = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            style: theme.textTheme.headlineLarge?.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: -.8,
            ),
          ),
        ),
        if (lead case final String description) ...[
          const SizedBox(height: 8),
          Text(
            description,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
        const SizedBox(height: 24),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: children,
        ),
      ],
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: ColoredBox(
        color: canvas,
        child: SizedBox.expand(
          child: Theme(
            data: formTheme,
            child: SafeArea(
              child: LayoutBuilder(
                builder: (context, viewport) {
                  final roomForArtwork =
                      viewport.maxHeight >= 530 &&
                      MediaQuery.textScalerOf(context).scale(16) < 24;
                  final wide = roomForArtwork && viewport.maxWidth >= 760;
                  return SingleChildScrollView(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: EdgeInsets.symmetric(
                      horizontal: wide ? 40 : 24,
                      vertical: roomForArtwork ? 28 : 14,
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: wide ? 920 : 440),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const _SignInBrand(),
                            SizedBox(height: wide ? 36 : 24),
                            if (wide)
                              Row(
                                children: [
                                  const Expanded(
                                    child: _ApronArtwork(aspectRatio: 1.12),
                                  ),
                                  const SizedBox(width: 44),
                                  Expanded(child: form),
                                ],
                              )
                            else ...[
                              if (roomForArtwork) ...[
                                const _ApronArtwork(aspectRatio: 2.05),
                                const SizedBox(height: 26),
                              ],
                              form,
                            ],
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SignInBrand extends StatelessWidget {
  const _SignInBrand();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xFF7E1414),
            borderRadius: BorderRadius.circular(13),
          ),
          child: SizedBox.square(
            dimension: 44,
            child: Center(
              child: Image.asset(
                'assets/nags_logo.png',
                width: 27,
                height: 29,
                fit: BoxFit.contain,
                color: Colors.white,
                excludeFromSemantics: true,
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            'NAGS Operations',
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -.35),
          ),
        ),
      ],
    );
  }
}

class _ApronArtwork extends StatelessWidget {
  const _ApronArtwork({required this.aspectRatio});

  final double aspectRatio;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: aspectRatio,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Image.asset(
          'assets/sign_in_apron.jpg',
          fit: BoxFit.cover,
          alignment: const Alignment(.55, .3),
          excludeFromSemantics: true,
        ),
      ),
    );
  }
}

String _signInLabel(BuildContext context, String english) =>
    Localizations.localeOf(context).languageCode == 'ar'
    ? _arabicLabels[english] ?? english
    : english;

const _arabicLabels = {
  'Sign in': 'تسجيل الدخول',
  'Verify your sign-in': 'تحقق من تسجيل الدخول',
  'Enter a code from your authenticator app or a recovery code.':
      'أدخل رمز تطبيق المصادقة أو رمز الاسترداد.',
  'Password updated. Sign in again with your new password. Your saved work is still on this device.': 'تم تحديث كلمة المرور. سجّل الدخول مجددًا بكلمة المرور الجديدة. لا يزال عملك محفوظًا على هذا الجهاز.',
  'Authenticator or recovery code': 'رمز المصادقة أو الاسترداد',
  'Enter a code.': 'أدخل الرمز.',
  'Email': 'البريد الإلكتروني',
  'Enter your email.': 'أدخل بريدك الإلكتروني.',
  'Password': 'كلمة المرور',
  'Enter your password.': 'أدخل كلمة المرور.',
  'Show password': 'إظهار كلمة المرور',
  'Hide password': 'إخفاء كلمة المرور',
  'Please wait…': 'يرجى الانتظار…',
  'Verify and sign in': 'التحقق وتسجيل الدخول',
  'Back to sign-in': 'العودة إلى تسجيل الدخول',
};
