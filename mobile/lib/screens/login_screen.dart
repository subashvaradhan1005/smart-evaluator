import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/api_client.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _codeController = TextEditingController();
  final _passcodeController = TextEditingController();
  final _serverUrlController = TextEditingController();

  bool _obscurePasscode = true;
  bool _submitting = false;
  bool _showServerSettings = false;
  bool _testingServer = false;
  String? _errorMessage;
  String? _serverFeedback;
  bool _serverFeedbackOk = false;

  @override
  void initState() {
    super.initState();
    final app = context.read<AppState>();
    _serverUrlController.text = app.serverUrl;
  }

  @override
  void dispose() {
    _codeController.dispose();
    _passcodeController.dispose();
    _serverUrlController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();

    setState(() {
      _submitting = true;
      _errorMessage = null;
    });

    try {
      await context.read<AppState>().login(
            teacherCode: _codeController.text,
            passcode: _passcodeController.text,
          );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.isUnauthorized
            ? 'Invalid teacher code or passcode.'
            : e.message;
        if (e.isNetworkError) {
          _showServerSettings = true;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Sign in failed: $e';
      });
    } finally {
      if (mounted) {
        setState(() {
          _submitting = false;
        });
      }
    }
  }

  Future<void> _saveAndTestServer() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _testingServer = true;
      _serverFeedback = 'Checking /health…';
      _serverFeedbackOk = false;
    });
    final ok = await context.read<AppState>().updateServerUrl(
          _serverUrlController.text,
        );
    if (!mounted) return;
    setState(() {
      _testingServer = false;
      _serverFeedbackOk = ok;
      _serverFeedback = ok
          ? 'Connected to laptop server.'
          : 'Could not reach server. Verify IP and port.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Brand header
                        Center(
                          child: Container(
                            width: 68,
                            height: 68,
                            decoration: BoxDecoration(
                              color: AppColors.navy,
                              borderRadius: BorderRadius.circular(18),
                            ),
                            child: const Icon(
                              Icons.fact_check_rounded,
                              size: 36,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'Smart Evaluator',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                            color: AppColors.navy,
                            letterSpacing: -0.4,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'AI-Assisted Handwritten Answer Marking',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 28),

                        // Login card
                        AppCard(
                          padding: const EdgeInsets.all(20),
                          child: Form(
                            key: _formKey,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const Text(
                                  'Teacher Sign In',
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                TextFormField(
                                  controller: _codeController,
                                  textCapitalization: TextCapitalization.characters,
                                  autocorrect: false,
                                  textInputAction: TextInputAction.next,
                                  decoration: const InputDecoration(
                                    labelText: 'Teacher Code',
                                    hintText: 'TEACHER01',
                                    prefixIcon: Icon(Icons.badge_outlined),
                                  ),
                                  validator: (value) {
                                    if (value == null || value.trim().isEmpty) {
                                      return 'Enter your teacher code';
                                    }
                                    return null;
                                  },
                                ),
                                const SizedBox(height: 14),
                                TextFormField(
                                  controller: _passcodeController,
                                  obscureText: _obscurePasscode,
                                  textInputAction: TextInputAction.done,
                                  onFieldSubmitted: (_) => _submit(),
                                  decoration: InputDecoration(
                                    labelText: 'Passcode',
                                    hintText: 'Enter passcode',
                                    prefixIcon: const Icon(Icons.lock_outline),
                                    suffixIcon: IconButton(
                                      tooltip: _obscurePasscode
                                          ? 'Show passcode'
                                          : 'Hide passcode',
                                      icon: Icon(
                                        _obscurePasscode
                                            ? Icons.visibility_outlined
                                            : Icons.visibility_off_outlined,
                                      ),
                                      onPressed: () {
                                        setState(() {
                                          _obscurePasscode = !_obscurePasscode;
                                        });
                                      },
                                    ),
                                  ),
                                  validator: (value) {
                                    if (value == null || value.isEmpty) {
                                      return 'Enter your passcode';
                                    }
                                    return null;
                                  },
                                ),
                                if (_errorMessage != null) ...[
                                  const SizedBox(height: 14),
                                  Container(
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: AppColors.redSoft,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Row(
                                      children: [
                                        const Icon(
                                          Icons.error_outline,
                                          size: 18,
                                          color: AppColors.red,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            _errorMessage!,
                                            style: const TextStyle(
                                              color: AppColors.red,
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 18),
                                ElevatedButton(
                                  onPressed: _submitting ? null : _submit,
                                  child: _submitting
                                      ? const SizedBox(
                                          height: 20,
                                          width: 20,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2.2,
                                            color: Colors.white,
                                          ),
                                        )
                                      : const Text('Sign In'),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),

                        // Expandable server URL settings
                        AppCard(
                          padding: EdgeInsets.zero,
                          child: Column(
                            children: [
                              InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: () {
                                  setState(() {
                                    _showServerSettings = !_showServerSettings;
                                  });
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 12,
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.settings_ethernet_rounded,
                                        size: 20,
                                        color: AppColors.textSecondary,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          'Server URL: ${app.serverUrl}',
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: AppColors.textSecondary,
                                          ),
                                        ),
                                      ),
                                      Icon(
                                        _showServerSettings
                                            ? Icons.expand_less
                                            : Icons.expand_more,
                                        color: AppColors.textSecondary,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              if (_showServerSettings) ...[
                                const Divider(),
                                Padding(
                                  padding: const EdgeInsets.all(14),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      TextField(
                                        controller: _serverUrlController,
                                        keyboardType: TextInputType.url,
                                        autocorrect: false,
                                        decoration: const InputDecoration(
                                          labelText: 'Laptop Server Base URL',
                                          hintText: 'http://192.168.43.1:8000',
                                          prefixIcon: Icon(Icons.dns_outlined),
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 6,
                                        children: [
                                          ActionChip(
                                            label: const Text('USB (127.0.0.1)'),
                                            onPressed: () {
                                              _serverUrlController.text =
                                                  'http://127.0.0.1:8000';
                                            },
                                          ),
                                          ActionChip(
                                            label: const Text('Hotspot (192.168.43.1)'),
                                            onPressed: () {
                                              _serverUrlController.text =
                                                  'http://192.168.43.1:8000';
                                            },
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      const Text(
                                        'USB cable: run adb reverse tcp:8000 tcp:8000 on laptop.\n'
                                        'Wi-Fi hotspot: enter your laptop LAN IP shown by uvicorn.',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: AppColors.textMuted,
                                          height: 1.35,
                                        ),
                                      ),
                                      if (_serverFeedback != null) ...[
                                        const SizedBox(height: 10),
                                        Text(
                                          _serverFeedback!,
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                            color: _serverFeedbackOk
                                                ? AppColors.green
                                                : AppColors.red,
                                          ),
                                        ),
                                      ],
                                      const SizedBox(height: 10),
                                      FilledButton.icon(
                                        onPressed:
                                            _testingServer ? null : _saveAndTestServer,
                                        icon: const Icon(Icons.network_check),
                                        label: const Text('Save & Test Connection'),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // Live server connected indicator at the foot (Phase-I Fig 10)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: ServerStatusPill(
                      isReachable: app.isServerReachable,
                      checking: app.checkingHealth,
                      serverUrl: app.serverUrl,
                      modelsReady: app.serverHealth?.modelsReady ?? true,
                      device: app.serverHealth?.device,
                      onTap: () => context.read<AppState>().checkHealth(),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Recheck server status',
                    icon: const Icon(Icons.refresh, size: 20, color: AppColors.textSecondary),
                    onPressed: app.checkingHealth
                        ? null
                        : () => context.read<AppState>().checkHealth(),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
