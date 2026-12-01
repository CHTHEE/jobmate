import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/widgets/auth_layout.dart';
import '../../shared/widgets/auth_style.dart';
import '../../shared/widgets/loading_overlay.dart';
import '../../shared/widgets/design_primitives.dart';
import '../../shared/navigation/app_routes.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isLoading = false;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LoadingOverlay(
      isLoading: _isLoading,
      inline: true,
      child: Scaffold(
        body: AuthLayout(
          branded: true,
          showRegistrationLink: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Sign in to JobMate', style: AuthStyle.title),
              const SizedBox(height: 20),
              AuthField(
                label: 'Email',
                controller: _emailController,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.username],
              ),
              AuthField(
                label: 'Password',
                controller: _passwordController,
                password: true,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _handleLogin(),
                autofillHints: const [AutofillHints.password],
                bottomSpacing: 4,
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 0,
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: _isLoading
                      ? null
                      : () {
                          AppRoutes.pendingAuthEmail = _emailController.text
                              .trim();
                          context.push<void>(AppRoutes.forgotPassword);
                        },
                  child: const Text('Forgot Password?'),
                ),
              ),
              const SizedBox(height: 4),
              FilledButton(
                onPressed: _isLoading ? null : _handleLogin,
                child: ActionButtonLabel(
                  label: _isLoading ? 'Signing in...' : 'Sign In',
                  loading: _isLoading,
                ),
              ),
              const SizedBox(height: 16),
              TextButton(
                onPressed: _isLoading
                    ? null
                    : () {
                        context.push<void>(AppRoutes.signUp);
                      },
                child: const Text('Don\'t have an account? Sign up'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _handleLogin() async {
    if (_isLoading) return;

    final email = _emailController.text.trim();
    final password = _passwordController.text;

    if (email.isEmpty || password.isEmpty) {
      _showMessage('Please enter both email and password.');
      return;
    }
    FocusScope.of(context).unfocus();

    setState(() {
      _isLoading = true;
    });

    try {
      final response = await Supabase.instance.client.auth.signInWithPassword(
        email: email,
        password: password,
      );

      if (response.session != null) {
        _showMessage('Login successful.');
      } else {
        _showMessage('No session was returned. Please try again.');
      }
    } on AuthException catch (error) {
      if (error.code == 'email_not_confirmed') {
        if (!mounted) return;

        AppRoutes.pendingAuthEmail = email;
        AppRoutes.pendingEmailCooldown = false;
        context.push<void>(AppRoutes.verifyEmail);
      } else {
        _showMessage(error.message);
      }
    } catch (_) {
      _showMessage('Unable to log in. Please try again.');
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }
}
