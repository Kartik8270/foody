import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../models/food_product.dart';
import '../services/store_service.dart';

class AdminPage extends StatelessWidget {
  const AdminPage({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Admin dashboard'),
          bottom: const TabBar(
            tabs: [
              Tab(icon: Icon(Icons.inventory_2_outlined), text: 'Inventory'),
              Tab(icon: Icon(Icons.receipt_long_outlined), text: 'Orders'),
            ],
          ),
        ),
        body: const TabBarView(children: [_InventoryTab(), _AdminOrdersTab()]),
      ),
    );
  }
}

class _InventoryTab extends StatelessWidget {
  const _InventoryTab();

  Future<void> _showEditor(BuildContext context, [FoodProduct? product]) async {
    final name = TextEditingController(text: product?.name ?? '');
    final description = TextEditingController(text: product?.description ?? '');
    final category = TextEditingController(text: product?.category ?? '');
    final price = TextEditingController(
      text: product == null ? '' : product.price.toStringAsFixed(2),
    );
    final image = TextEditingController(text: product?.imageAsset ?? 'images/');
    var active = product?.isActive ?? true;

    final submitted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(product == null ? 'Add food item' : 'Edit food item'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: name, decoration: const InputDecoration(labelText: 'Name')),
                TextField(
                  controller: description,
                  decoration: const InputDecoration(labelText: 'Description'),
                ),
                TextField(
                  controller: category,
                  decoration: const InputDecoration(labelText: 'Category'),
                ),
                TextField(
                  controller: price,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Price in USD'),
                ),
                TextField(
                  controller: image,
                  decoration: const InputDecoration(labelText: 'Image asset path'),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Available in menu'),
                  value: active,
                  onChanged: (value) => setDialogState(() => active = value),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (submitted == true) {
      try {
        final parsedPrice = double.parse(price.text.trim());
        if (!image.text.trim().startsWith('images/')) {
          throw const FormatException('Image path must start with images/.');
        }
        await StoreService.instance.saveProduct(
          FoodProduct(
            id: product?.id ?? '',
            name: name.text.trim(),
            description: description.text.trim(),
            category: category.text.trim().isEmpty ? 'Other' : category.text.trim(),
            imageAsset: image.text.trim(),
            priceCents: (parsedPrice * 100).round(),
            isActive: active,
          ),
        );
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Inventory saved.')),
          );
        }
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not save product: $error')),
          );
        }
      }
    }

    name.dispose();
    description.dispose();
    category.dispose();
    price.dispose();
    image.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showEditor(context),
        icon: const Icon(Icons.add),
        label: const Text('Add item'),
      ),
      body: StreamBuilder<List<FoodProduct>>(
        stream: StoreService.instance.watchProducts(includeInactive: true),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(child: Text('Could not load inventory: ${snapshot.error}'));
          }
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          if (snapshot.data!.isEmpty) {
            return const Center(child: Text('No inventory yet. Add a food item to start.'));
          }
          return ListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
            itemCount: snapshot.data!.length,
            itemBuilder: (context, index) {
              final product = snapshot.data![index];
              return ListTile(
                leading: CircleAvatar(
                  child: product.imageAsset.startsWith('images/')
                      ? ClipOval(
                          child: Image.asset(
                            product.imageAsset,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const Icon(Icons.fastfood),
                          ),
                        )
                      : const Icon(Icons.fastfood),
                ),
                title: Text(product.name),
                subtitle: Text(
                  '\$${product.price.toStringAsFixed(2)} · '
                  '${product.isActive ? 'Available' : 'Hidden'}',
                ),
                onTap: () => _showEditor(context, product),
                trailing: IconButton(
                  tooltip: 'Delete product',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    final delete = await showDialog<bool>(
                      context: context,
                      builder: (dialogContext) => AlertDialog(
                        title: const Text('Delete item?'),
                        content: Text('Remove ${product.name} from the menu?'),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(dialogContext, false),
                            child: const Text('Cancel'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(dialogContext, true),
                            child: const Text('Delete'),
                          ),
                        ],
                      ),
                    );
                    if (delete != true) return;
                    try {
                      await StoreService.instance.deleteProduct(product.id);
                    } catch (error) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Could not delete product: $error')),
                        );
                      }
                    }
                  },
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _AdminOrdersTab extends StatelessWidget {
  const _AdminOrdersTab();

  static const statuses = [
    'confirmed',
    'preparing',
    'ready',
    'out_for_delivery',
    'delivered',
  ];

  Future<void> _changeStatus(
    BuildContext context,
    String orderId,
    String status,
  ) async {
    try {
      await StoreService.instance.updateOrderStatus(orderId, status);
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update order: $error')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
      stream: StoreService.instance.watchAllOrders(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(child: Text('Could not load orders: ${snapshot.error}'));
        }
        if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
        if (snapshot.data!.isEmpty) return const Center(child: Text('No orders yet.'));
        return ListView.builder(
          itemCount: snapshot.data!.length,
          itemBuilder: (context, index) {
            final order = snapshot.data![index];
            final data = order.data();
            final status = data['status'] as String? ?? 'confirmed';
            return Card(
              margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Order ${order.id.substring(0, 8)} · ${data['userId'] ?? ''}'),
                    Text(data['deliveryAddress'] as String? ?? ''),
                    Text(
                      '\$${(((data['totalCents'] as num?)?.toInt() ?? 0) / 100).toStringAsFixed(2)}'
                      ' · ${data['paymentMethod'] ?? 'payment'}',
                    ),
                    if (statuses.contains(status))
                      DropdownButton<String>(
                        value: status,
                        isExpanded: true,
                        items: statuses
                            .map((value) => DropdownMenuItem(
                                  value: value,
                                  child: Text(value.replaceAll('_', ' ')),
                                ))
                            .toList(),
                        onChanged: (value) {
                          if (value != null && value != status) {
                            _changeStatus(context, order.id, value);
                          }
                        },
                      )
                    else
                      Text('Status: ${status.replaceAll('_', ' ')}'),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}
