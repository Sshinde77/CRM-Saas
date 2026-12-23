import 'package:flutter/material.dart';

import '../../constants/app_colors.dart';
import '../../providers/api_provider.dart';
import '../../services/api_service.dart';
import '../shared/role_home_screen.dart';

/// Last step of a Google or Apple sign-in that has no CRM account yet.
///
/// The backend returns a one-time `registration_code` (valid 30 minutes). The
/// account email comes from the identity provider and cannot be edited.
class CompleteRegistrationScreen extends StatefulWidget {
  final String registrationCode;

  const CompleteRegistrationScreen({super.key, required this.registrationCode});

  @override
  State<CompleteRegistrationScreen> createState() =>
      _CompleteRegistrationScreenState();
}

class _CompleteRegistrationScreenState
    extends State<CompleteRegistrationScreen> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _adminName = TextEditingController();
  final _organization = TextEditingController();
  final _password = TextEditingController();

  bool _loadingInfo = true;
  bool _submitting = false;
  bool _obscure = true;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadInfo());
  }

  @override
  void dispose() {
    _email.dispose();
    _adminName.dispose();
    _organization.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _loadInfo() async {
    setState(() {
      _loadingInfo = true;
      _loadError = null;
    });
    try {
      final info = await ApiProviderScope.read(
        context,
      ).fetchSocialRegistrationInfo(registrationCode: widget.registrationCode);
      if (!mounted) return;
      setState(() {
        _email.text = info.email;
        if (_adminName.text.isEmpty) _adminName.text = info.name;
        _loadingInfo = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingInfo = false;
        _loadError = error is ApiException
            ? error.message
            : 'Could not load your registration details.';
      });
    }
  }

  String? _passwordError(String? value) {
    final text = value ?? '';
    if (text.length < 8) return 'Use at least 8 characters.';
    if (!RegExp(r'[A-Za-z]').hasMatch(text) || !RegExp(r'\d').hasMatch(text)) {
      return 'Include at least one letter and one digit.';
    }
    return null;
  }

  Future<void> _submit() async {
    if (_submitting || !(_formKey.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();
    setState(() => _submitting = true);
    try {
      final provider = ApiProviderScope.read(context);
      final session = await provider.completeSocialRegistration(
        registrationCode: widget.registrationCode,
        organizationName: _organization.text.trim(),
        adminName: _adminName.text.trim(),
        password: _password.text,
      );
      if (!mounted) return;
      final role = provider.currentUser?.role ?? session.user?.role;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => RoleHomeScreen.forRole(role)),
        (_) => false,
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error is ApiException
                ? error.message
                : 'Registration failed. Please try again.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  InputDecoration _decoration(String label, {Widget? suffix}) =>
      InputDecoration(
        labelText: label,
        suffixIcon: suffix,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.adminSidebarBg,
      appBar: AppBar(title: const Text('Complete registration')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: AppColors.surfaceOverlay,
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(color: AppColors.borderLight),
                ),
                child: _loadingInfo
                    ? const Padding(
                        padding: EdgeInsets.symmetric(vertical: 32),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    : _loadError != null
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_loadError!, textAlign: TextAlign.center),
                          const SizedBox(height: 16),
                          FilledButton(
                            onPressed: _loadInfo,
                            child: const Text('Retry'),
                          ),
                          TextButton(
                            onPressed: () => Navigator.of(context).pop(),
                            child: const Text('Back to sign in'),
                          ),
                        ],
                      )
                    : Form(
                        key: _formKey,
                        autovalidateMode: AutovalidateMode.onUserInteraction,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Text(
                              'No account was found for this sign-in. '
                              'Create your organization to continue.',
                            ),
                            const SizedBox(height: 16),
                            TextFormField(
                              controller: _email,
                              readOnly: true,
                              enabled: false,
                              decoration: _decoration('Email'),
                            ),
                            const SizedBox(height: 14),
                            TextFormField(
                              controller: _organization,
                              textInputAction: TextInputAction.next,
                              decoration: _decoration('Organization name'),
                              validator: (v) =>
                                  (v ?? '').trim().isEmpty ? 'Required' : null,
                            ),
                            const SizedBox(height: 14),
                            TextFormField(
                              controller: _adminName,
                              textInputAction: TextInputAction.next,
                              decoration: _decoration('Your name'),
                              validator: (v) =>
                                  (v ?? '').trim().isEmpty ? 'Required' : null,
                            ),
                            const SizedBox(height: 14),
                            TextFormField(
                              controller: _password,
                              obscureText: _obscure,
                              decoration: _decoration(
                                'Password',
                                suffix: IconButton(
                                  icon: Icon(
                                    _obscure
                                        ? Icons.visibility_off_outlined
                                        : Icons.visibility_outlined,
                                  ),
                                  onPressed: () =>
                                      setState(() => _obscure = !_obscure),
                                ),
                              ),
                              validator: _passwordError,
                            ),
                            const SizedBox(height: 20),
                            FilledButton(
                              onPressed: _submitting ? null : _submit,
                              child: _submitting
                                  ? const SizedBox(
                                      height: 18,
                                      width: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Text('Create account'),
                            ),
                          ],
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
