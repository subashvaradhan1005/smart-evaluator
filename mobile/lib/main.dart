import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'screens/exams_screen.dart';
import 'screens/login_screen.dart';
import 'state/app_state.dart';
import 'theme/app_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SmartEvaluatorApp());
}

class SmartEvaluatorApp extends StatelessWidget {
  const SmartEvaluatorApp({
    super.key,
    this.appState,
  });

  final AppState? appState;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<AppState>(
      create: (_) {
        final state = appState ?? AppState();
        state.initialize();
        return state;
      },
      child: MaterialApp(
        title: 'Smart Evaluator',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        home: const _RootGate(),
      ),
    );
  }
}

class _RootGate extends StatelessWidget {
  const _RootGate();

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();

    if (app.initializing) {
      return const Scaffold(
        backgroundColor: AppColors.navy,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.fact_check_rounded,
                size: 56,
                color: Colors.white,
              ),
              SizedBox(height: 14),
              Text(
                'Smart Evaluator',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
              SizedBox(height: 20),
              CircularProgressIndicator(
                valueColor: AlwaysStoppedAnimation<Color>(AppColors.tealSoft),
              ),
            ],
          ),
        ),
      );
    }

    return app.isAuthenticated ? const ExamsScreen() : const LoginScreen();
  }
}
