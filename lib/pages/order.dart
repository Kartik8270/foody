import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../services/store_service.dart';

class Order extends StatelessWidget {
  const Order({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('My orders')),
      body: StreamBuilder<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
        stream: StoreService.instance.watchOrders(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(child: Text('Could not load orders: ${snapshot.error}'));
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final orders = snapshot.data!;
          if (orders.isEmpty) {
            return const Center(child: Text('Your orders will appear here.'));
          }
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: orders.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final order = orders[index];
              final data = order.data();
              final items = (data['items'] as List<dynamic>? ?? const [])
                  .whereType<Map<String, dynamic>>()
                  .map((item) => '${item['name']} × ${item['quantity']}')
                  .join(', ');
              final totalCents = (data['totalCents'] as num?)?.toInt() ?? 0;
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Order ${order.id.substring(0, 8)}',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                          _StatusChip(status: data['status'] as String? ?? 'pending'),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(items.isEmpty ? 'Items unavailable' : items),
                      const SizedBox(height: 8),
                      Text('Deliver to: ${data['deliveryAddress'] ?? 'Address unavailable'}'),
                      const SizedBox(height: 8),
                      Text(
                        '\$${(totalCents / 100).toStringAsFixed(2)} · '
                        '${data['paymentMethod'] ?? 'payment'} · '
                        '${data['paymentStatus'] ?? 'pending'}',
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) => Chip(
        label: Text(status.replaceAll('_', ' ')),
        visualDensity: VisualDensity.compact,
      );
}
