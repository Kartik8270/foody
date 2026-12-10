import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_stripe/flutter_stripe.dart';

import 'package:foody/pages/Bottom_Nav.dart';
import 'package:foody/pages/signup.dart';
import 'package:foody/services/store_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();

  const stripeKey = String.fromEnvironment('STRIPE_PUBLISHABLE_KEY');
  if (stripeKey.isNotEmpty &&
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS)) {
    Stripe.publishableKey = stripeKey;
    await Stripe.instance.applySettings();
  }

  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Foody',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepOrange),
        useMaterial3: true,
      ),
      home: StreamBuilder<User?>(
        stream: FirebaseAuth.instance.authStateChanges(),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            );
          }
          if (snapshot.hasError) {
            return Scaffold(
              body: Center(child: Text('Authentication error: ${snapshot.error}')),
            );
          }
          if (snapshot.data != null) return const _UserRecordGate();
          return const SignUpPage();
        },
      ),
    );
  }
}

class _UserRecordGate extends StatefulWidget {
  const _UserRecordGate();

  @override
  State<_UserRecordGate> createState() => _UserRecordGateState();
}

class _UserRecordGateState extends State<_UserRecordGate> {
  late Future<void> _recordFuture;

  @override
  void initState() {
    super.initState();
    _recordFuture = StoreService.instance.ensureUserRecord();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
        future: _recordFuture,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Scaffold(
              body: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Could not initialize your account: ${snapshot.error}'),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: () => setState(
                          () => _recordFuture = StoreService.instance.ensureUserRecord(),
                        ),
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }
          if (snapshot.connectionState != ConnectionState.done) {
            return const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            );
          }
          return const BottomNav();
        },
      );
}