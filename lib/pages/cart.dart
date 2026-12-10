import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../services/store_service.dart';

class CartPage extends StatefulWidget {
  const CartPage({super.key});

  @override
  State<CartPage> createState() => _CartPageState();
}

class _CartPageState extends State<CartPage> {
  final _addressController = TextEditingController();
  String _paymentMethod = 'card';
  bool _isCheckingOut = false;

  @override
  void dispose() {
    _addressController.dispose();
    super.dispose();
  }

  Future<void> _checkout(List<Map<String, dynamic>> cart) async {
    final address = _addressController.text.trim();
    if (address.length < 8) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a complete delivery address.')),
      );
      return;
    }
    setState(() => _isCheckingOut = true);
    final items = cart
        .map((item) => {
              'productId': item['productId'],
              'quantity': (item['quantity'] as num).toInt(),
            })
        .toList();
    try {
      final service = StoreService.instance;
      final orderId = switch (_paymentMethod) {
        'cash' => await service.createCashOrder(items, address),
        'wallet' => await service.createWalletOrder(items, address),
        _ => await service.createCardOrder(items, address),
      };
      await service.clearCart();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Order placed successfully (${orderId.substring(0, 8)}).')),
      );
      Navigator.pop(context);
    } on FirebaseException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message ?? 'Checkout failed. Please try again.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Checkout failed: $error')),
      );
    } finally {
      if (mounted) setState(() => _isCheckingOut = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Your cart')),
      body: StreamBuilder<List<Map<String, dynamic>>>(
        stream: StoreService.instance.watchCart(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(child: Text('Could not load cart: ${snapshot.error}'));
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final cart = snapshot.data!;
          if (cart.isEmpty) return const Center(child: Text('Your cart is empty.'));

          final totalCents = cart.fold<int>(
            0,
            (total, item) =>
                total +
                ((item['priceCents'] as num?)?.toInt() ?? 0) *
                    ((item['quantity'] as num?)?.toInt() ?? 0),
          );
          return Column(
            children: [
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: cart.length,
                  separatorBuilder: (_, __) => const Divider(),
                  itemBuilder: (context, index) {
                    final item = cart[index];
                    final quantity = (item['quantity'] as num?)?.toInt() ?? 1;
                    final priceCents = (item['priceCents'] as num?)?.toInt() ?? 0;
                    final imageAsset = item['imageAsset'] as String? ?? '';
                    return ListTile(
                      leading: SizedBox(
                        width: 52,
                        height: 52,
                        child: imageAsset.startsWith('images/')
                            ? Image.asset(imageAsset, fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => const Icon(Icons.fastfood))
                            : const Icon(Icons.fastfood),
                      ),
                      title: Text(item['name'] as String? ?? 'Food item'),
                      subtitle: Text(
                        '\$${(priceCents / 100).toStringAsFixed(2)} each',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Remove one',
                            onPressed: () => StoreService.instance.updateCartQuantity(
                              item['productId'] as String,
                              quantity - 1,
                            ),
                            icon: const Icon(Icons.remove_circle_outline),
                          ),
                          Text('$quantity'),
                          IconButton(
                            tooltip: 'Add one',
                            onPressed: () => StoreService.instance.updateCartQuantity(
                              item['productId'] as String,
                              quantity + 1,
                            ),
                            icon: const Icon(Icons.add_circle_outline),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _addressController,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                        labelText: 'Delivery address',
                        prefixIcon: Icon(Icons.location_on_outlined),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      value: _paymentMethod,
                      decoration: const InputDecoration(
                        labelText: 'Payment method',
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(value: 'card', child: Text('Credit / debit card')),
                        DropdownMenuItem(value: 'wallet', child: Text('Foody wallet')),
                        DropdownMenuItem(value: 'cash', child: Text('Cash on delivery')),
                      ],
                      onChanged: (value) => setState(() => _paymentMethod = value ?? 'card'),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Total', style: TextStyle(fontWeight: FontWeight.bold)),
                        Text('\$${(totalCents / 100).toStringAsFixed(2)}',
                            style: const TextStyle(fontWeight: FontWeight.bold)),
                      ],
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: _isCheckingOut ? null : () => _checkout(cart),
                      child: _isCheckingOut
                          ? const SizedBox(
                              height: 20,
                              width: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('Place order'),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
