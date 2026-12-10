import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../services/store_service.dart';

class Wallet extends StatefulWidget {
  const Wallet({super.key});

  @override
  State<Wallet> createState() => _WalletState();
}

class _WalletState extends State<Wallet> {
  bool _isAddingMoney = false;

  Future<void> _topUp(int amountCents) async {
    setState(() => _isAddingMoney = true);
    try {
      await StoreService.instance.topUpWallet(amountCents);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Payment submitted. Your balance updates when Stripe confirms it.'),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not add money: $error')),
      );
    } finally {
      if (mounted) setState(() => _isAddingMoney = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Wallet')),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: StoreService.instance.watchUser(),
        builder: (context, userSnapshot) {
          if (userSnapshot.hasError) {
            return Center(child: Text('Could not load wallet: ${userSnapshot.error}'));
          }
          if (!userSnapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final balanceCents =
              (userSnapshot.data!.data()?['balanceCents'] as num?)?.toInt() ?? 0;
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Card(
                color: Theme.of(context).colorScheme.primaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Available balance'),
                      const SizedBox(height: 8),
                      Text(
                        '\$${(balanceCents / 100).toStringAsFixed(2)}',
                        style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                      ),
                      const SizedBox(height: 8),
                      const Text('Balance is updated securely after payment confirmation.'),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 22),
              Text('Add money', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [1000, 2000, 5000, 10000].map((amount) {
                  return OutlinedButton(
                    onPressed: _isAddingMoney ? null : () => _topUp(amount),
                    child: Text('\$${(amount / 100).toStringAsFixed(0)}'),
                  );
                }).toList(),
              ),
              if (_isAddingMoney) ...[
                const SizedBox(height: 16),
                const Center(child: CircularProgressIndicator()),
              ],
              const SizedBox(height: 28),
              Text('Transactions', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              StreamBuilder<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
                stream: StoreService.instance.watchWalletHistory(),
                builder: (context, historySnapshot) {
                  if (historySnapshot.hasError) {
                    return Text('Could not load transactions: ${historySnapshot.error}');
                  }
                  if (!historySnapshot.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final transactions = historySnapshot.data!;
                  if (transactions.isEmpty) {
                    return const Padding(
                      padding: EdgeInsets.symmetric(vertical: 20),
                      child: Text('Your wallet activity will appear here.'),
                    );
                  }
                  return Column(
                    children: transactions.map((transaction) {
                      final data = transaction.data();
                      final cents = (data['amountCents'] as num?)?.toInt() ?? 0;
                      final isCredit = cents >= 0;
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: CircleAvatar(
                          child: Icon(isCredit ? Icons.south_west : Icons.north_east),
                        ),
                        title: Text(data['type'] == 'top_up' ? 'Wallet top-up' : 'Order payment'),
                        subtitle: Text(_formatDate(data['createdAt'])),
                        trailing: Text(
                          '${isCredit ? '+' : '-'}\$${(cents.abs() / 100).toStringAsFixed(2)}',
                          style: TextStyle(
                            color: isCredit ? Colors.green : Colors.red,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      );
                    }).toList(),
                  );
                },
              ),
            ],
          );
        },
      ),
    );
  }

  String _formatDate(dynamic value) {
    if (value is! Timestamp) return 'Just now';
    final date = value.toDate();
    return '${date.month}/${date.day}/${date.year}';
  }
}
