import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/config/app_config.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_text_field.dart';
import '../../../../core/widgets/glass_container.dart';
import '../controllers/auth_controller.dart';

class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final _signInFormKey = GlobalKey<FormState>();
  final _signUpFormKey = GlobalKey<FormState>();

  // Sign In Controllers
  final _signInEmailController = TextEditingController();
  final _signInPasswordController = TextEditingController();

  // Sign Up Controllers
  final _signUpNameController = TextEditingController();
  final _signUpPhoneController = TextEditingController(text: 'Android Phone');
  final _signUpEmailController = TextEditingController();
  final _signUpPasswordController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    _signInEmailController.dispose();
    _signInPasswordController.dispose();
    _signUpNameController.dispose();
    _signUpPhoneController.dispose();
    _signUpEmailController.dispose();
    _signUpPasswordController.dispose();
    super.dispose();
  }

  Future<void> _handleSignIn() async {
    if (!_signInFormKey.currentState!.validate()) return;
    final success = await ref.read(authActionControllerProvider.notifier).signIn(
          _signInEmailController.text.trim(),
          _signInPasswordController.text,
        );
    if (success && mounted) {
      context.go('/home');
    }
  }

  Future<void> _handleSignUp() async {
    if (!_signUpFormKey.currentState!.validate()) return;
    final success = await ref.read(authActionControllerProvider.notifier).signUp(
          email: _signUpEmailController.text.trim(),
          password: _signUpPasswordController.text,
          name: _signUpNameController.text.trim(),
          phoneModel: _signUpPhoneController.text.trim(),
        );
    if (success && mounted) {
      context.go('/onboarding/family');
    }
  }

  @override
  Widget build(BuildContext context) {
    final authAction = ref.watch(authActionControllerProvider);
    final isLoading = authAction.isLoading;

    return Scaffold(
      backgroundColor: AppTheme.background,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 16.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // App Logo / Title
                Center(
                  child: Container(
                    width: 84,
                    height: 84,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(
                        color: AppTheme.copper.withOpacity(0.4),
                        width: 1.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: AppTheme.copper.withOpacity(0.28),
                          blurRadius: 22,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(22.5),
                      child: Image.asset(
                        'assets/images/nearo_logo.png',
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                const Text(
                  AppConfig.appName,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.textPrimary,
                    letterSpacing: -0.5,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Private & Encrypted Family Location Tracking',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    color: AppTheme.textSecondary,
                  ),
                ),
                const SizedBox(height: 28),

                // Configuration Status Banner when Mumbai Supabase credentials are pending
                if (!AppConfig.hasSupabaseConfig) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    margin: const EdgeInsets.only(bottom: 20),
                    decoration: BoxDecoration(
                      color: AppTheme.warningAmber.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppTheme.warningAmber.withOpacity(0.45)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Row(
                          children: [
                            Icon(Icons.cloud_off_rounded, color: AppTheme.warningAmber, size: 20),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Mumbai Backend Pending Configuration',
                                style: TextStyle(
                                  color: AppTheme.warningAmber,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Awaiting your Mumbai Supabase URL and anon/publishable key. '
                          'Authentication, family rooms, and live sync activate automatically once injected.',
                          style: TextStyle(color: AppTheme.textSecondary, fontSize: 12, height: 1.35),
                        ),
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          onPressed: () {
                            ref.read(offlinePreviewModeProvider.notifier).state = true;
                            context.go('/map');
                          },
                          icon: const Icon(Icons.map_rounded, size: 16, color: AppTheme.copperLight),
                          label: const Text(
                            'Preview Mappls Map & Local Tools',
                            style: TextStyle(color: AppTheme.copperLight, fontWeight: FontWeight.w600, fontSize: 12),
                          ),
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(color: AppTheme.copper.withOpacity(0.5)),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                // Error Banner
                if (authAction.hasError) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    margin: const EdgeInsets.only(bottom: 20),
                    decoration: BoxDecoration(
                      color: AppTheme.sosRed.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.sosRed.withOpacity(0.4)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.error_outline, color: AppTheme.sosRed, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            authAction.error.toString(),
                            style: const TextStyle(color: AppTheme.sosRed, fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                // Card with Tabs
                GlassContainer(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      // Tab Selector
                      Container(
                        height: 46,
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceElevated,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: TabBar(
                          controller: _tabController,
                          indicator: BoxDecoration(
                            color: AppTheme.copper,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          indicatorSize: TabBarIndicatorSize.tab,
                          dividerColor: Colors.transparent,
                          labelColor: Colors.white,
                          unselectedLabelColor: AppTheme.textMuted,
                          labelPadding: const EdgeInsets.symmetric(horizontal: 8),
                          labelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                          tabs: const [
                            Tab(child: FittedBox(fit: BoxFit.scaleDown, child: Text('Sign In'))),
                            Tab(child: FittedBox(fit: BoxFit.scaleDown, child: Text('Create Account'))),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),

                      // Tab Views
                      SizedBox(
                        height: 348,
                        child: TabBarView(
                          controller: _tabController,
                          children: [
                            // Sign In Tab
                            Form(
                              key: _signInFormKey,
                              child: Column(
                                children: [
                                  AppTextField(
                                    controller: _signInEmailController,
                                    label: 'Email Address',
                                    hint: 'member@family.com',
                                    prefixIcon: Icons.email_outlined,
                                    keyboardType: TextInputType.emailAddress,
                                    validator: (val) {
                                      if (val == null || val.trim().isEmpty) return 'Email is required';
                                      if (!val.contains('@')) return 'Enter a valid email address';
                                      return null;
                                    },
                                  ),
                                  const SizedBox(height: 14),
                                  AppTextField(
                                    controller: _signInPasswordController,
                                    label: 'Password',
                                    hint: '••••••••',
                                    prefixIcon: Icons.lock_outline,
                                    isPassword: true,
                                    validator: (val) {
                                      if (val == null || val.isEmpty) return 'Password is required';
                                      return null;
                                    },
                                  ),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: TextButton(
                                      onPressed: isLoading
                                          ? null
                                          : () => _showForgotPasswordDialog(
                                                context,
                                                ref,
                                                initialEmail:
                                                    _signInEmailController.text.trim(),
                                              ),
                                      style: TextButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 4, vertical: 2),
                                        minimumSize: const Size(0, 30),
                                      ),
                                      child: const Text(
                                        'Forgot Password? (Reset via Email OTP)',
                                        style: TextStyle(
                                          color: AppTheme.copperLight,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const Spacer(),
                                  AppButton(
                                    text: 'Sign In',
                                    isLoading: isLoading,
                                    icon: Icons.login_rounded,
                                    onPressed: _handleSignIn,
                                  ),
                                ],
                              ),
                            ),

                            // Sign Up Tab
                            Form(
                              key: _signUpFormKey,
                              child: Column(
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: AppTextField(
                                          controller: _signUpNameController,
                                          label: 'Your Name',
                                          hint: 'Mom / Dad / Alex',
                                          prefixIcon: Icons.person_outline,
                                          validator: (val) {
                                            if (val == null || val.trim().isEmpty) return 'Required';
                                            return null;
                                          },
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: AppTextField(
                                          controller: _signUpPhoneController,
                                          label: 'Phone Model',
                                          hint: 'Samsung A54',
                                          prefixIcon: Icons.phone_android_outlined,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  AppTextField(
                                    controller: _signUpEmailController,
                                    label: 'Email',
                                    hint: 'member@family.com',
                                    prefixIcon: Icons.email_outlined,
                                    keyboardType: TextInputType.emailAddress,
                                    validator: (val) {
                                      if (val == null || val.trim().isEmpty) return 'Email is required';
                                      if (!val.contains('@')) return 'Invalid email';
                                      return null;
                                    },
                                  ),
                                  const SizedBox(height: 12),
                                  AppTextField(
                                    controller: _signUpPasswordController,
                                    label: 'Password (min 6 chars)',
                                    hint: '••••••••',
                                    prefixIcon: Icons.lock_outline,
                                    isPassword: true,
                                    validator: (val) {
                                      if (val == null || val.length < 6) return 'At least 6 characters';
                                      return null;
                                    },
                                  ),
                                  const Spacer(),
                                  AppButton(
                                    text: 'Create Family Account',
                                    isLoading: isLoading,
                                    icon: Icons.person_add_alt_1_rounded,
                                    onPressed: _handleSignUp,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                const Center(
                  child: Text(
                    'Direct APK Release • v${AppConfig.appVersion} • Zero Analytics',
                    style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _showForgotPasswordDialog(
  BuildContext context,
  WidgetRef ref, {
  String initialEmail = '',
}) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ForgotPasswordOtpDialog(
      ref: ref,
      initialEmail: initialEmail,
    ),
  );
}

class _ForgotPasswordOtpDialog extends StatefulWidget {
  final WidgetRef ref;
  final String initialEmail;

  const _ForgotPasswordOtpDialog({
    required this.ref,
    required this.initialEmail,
  });

  @override
  State<_ForgotPasswordOtpDialog> createState() =>
      _ForgotPasswordOtpDialogState();
}

class _ForgotPasswordOtpDialogState extends State<_ForgotPasswordOtpDialog> {
  late final TextEditingController _emailController;
  final _otpController = TextEditingController();
  final _newPassController = TextEditingController();
  bool _otpSent = false;
  bool _isBusy = false;
  String? _statusText;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _emailController = TextEditingController(text: widget.initialEmail);
  }

  @override
  void dispose() {
    _emailController.dispose();
    _otpController.dispose();
    _newPassController.dispose();
    super.dispose();
  }

  Future<void> _sendOtp() async {
    final email = _emailController.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      setState(() => _errorText = 'Enter a valid registered email address.');
      return;
    }
    setState(() {
      _isBusy = true;
      _errorText = null;
      _statusText = null;
    });
    final ok = await widget.ref
        .read(authActionControllerProvider.notifier)
        .sendPasswordResetOtp(email);
    if (!mounted) return;
    if (ok) {
      setState(() {
        _otpSent = true;
        _isBusy = false;
        _statusText =
            'Reset OTP sent to $email. Check your inbox (and Spam folder), enter the code and your new password below.';
      });
    } else {
      final err = widget.ref.read(authActionControllerProvider).error;
      setState(() {
        _isBusy = false;
        _errorText = err?.toString() ?? 'Could not send reset email.';
      });
    }
  }

  Future<void> _verifyAndReset() async {
    final email = _emailController.text.trim();
    final otp = _otpController.text.trim();
    final newPass = _newPassController.text;
    if (otp.length < 6) {
      setState(() => _errorText = 'Enter the OTP code sent to your email.');
      return;
    }
    if (newPass.length < 6) {
      setState(() => _errorText = 'New password must be at least 6 characters.');
      return;
    }
    setState(() {
      _isBusy = true;
      _errorText = null;
    });
    final ok = await widget.ref
        .read(authActionControllerProvider.notifier)
        .verifyPasswordResetOtpAndSetPassword(
          email: email,
          token: otp,
          newPassword: newPass,
        );
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Password reset successfully!'),
          backgroundColor: AppTheme.successGreen,
        ),
      );
    } else {
      final err = widget.ref.read(authActionControllerProvider).error;
      setState(() {
        _isBusy = false;
        _errorText = err?.toString() ?? 'Invalid or expired OTP code.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: AppTheme.surfaceBorder),
      ),
      title: const Row(
        children: [
          Icon(Icons.mark_email_read_outlined,
              color: AppTheme.copperLight, size: 22),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Forgot Password (Email OTP)',
              style: TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Email OTP works even when you are logged out or locked out of the app.',
              style: TextStyle(
                color: AppTheme.textSecondary,
                fontSize: 12,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _emailController,
              enabled: !_otpSent && !_isBusy,
              keyboardType: TextInputType.emailAddress,
              style: const TextStyle(color: AppTheme.textPrimary, fontSize: 14),
              decoration: InputDecoration(
                labelText: 'Registered Email',
                filled: true,
                fillColor: AppTheme.surfaceElevated,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
            if (_otpSent) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _otpController,
                enabled: !_isBusy,
                keyboardType: TextInputType.number,
                style:
                    const TextStyle(color: AppTheme.textPrimary, fontSize: 14),
                decoration: InputDecoration(
                  labelText: 'Email OTP Code',
                  hintText: '6-digit code from email',
                  filled: true,
                  fillColor: AppTheme.surfaceElevated,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _newPassController,
                enabled: !_isBusy,
                obscureText: true,
                style:
                    const TextStyle(color: AppTheme.textPrimary, fontSize: 14),
                decoration: InputDecoration(
                  labelText: 'New Password (min 6 chars)',
                  filled: true,
                  fillColor: AppTheme.surfaceElevated,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ],
            if (_statusText != null) ...[
              const SizedBox(height: 10),
              Text(
                _statusText!,
                style: const TextStyle(
                    color: AppTheme.successGreen, fontSize: 12),
              ),
            ],
            if (_errorText != null) ...[
              const SizedBox(height: 8),
              Text(
                _errorText!,
                style: const TextStyle(color: AppTheme.sosRed, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isBusy ? null : () => Navigator.pop(context),
          child: const Text(
            'Cancel',
            style: TextStyle(color: AppTheme.textMuted),
          ),
        ),
        ElevatedButton(
          onPressed: _isBusy
              ? null
              : (_otpSent ? _verifyAndReset : _sendOtp),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.copper,
            foregroundColor: Colors.white,
          ),
          child: Text(
            _isBusy
                ? 'Please wait...'
                : (_otpSent ? 'Reset Password' : 'Send OTP'),
          ),
        ),
      ],
    );
  }
}

