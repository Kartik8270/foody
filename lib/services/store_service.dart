import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_stripe/flutter_stripe.dart';

import '../models/food_product.dart';

class StoreService {
  StoreService._();

  static final StoreService instance = StoreService._();

  final FirebaseFirestore _db = FirebaseFirestore.instance;
  final FirebaseFunctions _functions = FirebaseFunctions.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  String get _uid {
    final user = _auth.currentUser;
    if (user == null) throw StateError('Sign in to continue.');
    return user.uid;
  }

  Future<void> ensureUserRecord({String? displayName}) async {
    final user = _auth.currentUser;
    if (user == null) throw StateError('Sign in to continue.');
    final userRef = _db.collection('users').doc(user.uid);
    final normalizedName = displayName?.trim();

    await _db.runTransaction((transaction) async {
      final snapshot = await transaction.get(userRef);
      if (!snapshot.exists) {
        transaction.set(userRef, {
          'displayName': normalizedName ?? user.displayName ?? '',
          'email': user.email,
          'balanceCents': 0,
          'createdAt': FieldValue.serverTimestamp(),
        });
      } else if (normalizedName != null && normalizedName.isNotEmpty) {
        transaction.update(userRef, {
          'displayName': normalizedName,
          'email': user.email,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
    });
  }

  CollectionReference<Map<String, dynamic>> get _products =>
      _db.collection('products');

  Stream<List<FoodProduct>> watchProducts({bool includeInactive = false}) {
    Query<Map<String, dynamic>> query = _products;
    if (!includeInactive) query = query.where('isActive', isEqualTo: true);
    return query.snapshots().map(
      (snapshot) => snapshot.docs
          .map((doc) => FoodProduct.fromMap(doc.id, doc.data()))
          .toList(),
    );
  }

  Stream<DocumentSnapshot<Map<String, dynamic>>> watchUser() =>
      _db.collection('users').doc(_uid).snapshots();

  Stream<List<Map<String, dynamic>>> watchCart() => _db
      .collection('users')
      .doc(_uid)
      .collection('cart')
      .snapshots()
      .map((snapshot) => snapshot.docs
          .map((doc) => {...doc.data(), 'productId': doc.id})
          .toList());

  Future<void> addToCart(FoodProduct product, int quantity) async {
    final cartItem = _db
        .collection('users')
        .doc(_uid)
        .collection('cart')
        .doc(product.id);
    await _db.runTransaction((transaction) async {
      final existing = await transaction.get(cartItem);
      final oldQuantity =
          (existing.data()?['quantity'] as num?)?.toInt() ?? 0;
      final newQuantity = oldQuantity + quantity;
      if (newQuantity > 99) {
        throw StateError('A maximum of 99 of each item can be ordered.');
      }
      transaction.set(cartItem, {
        'quantity': newQuantity,
        'name': product.name,
        'imageAsset': product.imageAsset,
        'priceCents': product.priceCents,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });
  }

  Future<void> updateCartQuantity(String productId, int quantity) async {
    final item = _db
        .collection('users')
        .doc(_uid)
        .collection('cart')
        .doc(productId);
    if (quantity <= 0) {
      await item.delete();
    } else {
      await item.update({
        'quantity': quantity.clamp(1, 99).toInt(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
    }
  }

  Future<void> clearCart() async {
    final cart = await _db
        .collection('users')
        .doc(_uid)
        .collection('cart')
        .get();
    for (var start = 0; start < cart.docs.length; start += 450) {
      final batch = _db.batch();
      for (final item in cart.docs.skip(start).take(450)) {
        batch.delete(item.reference);
      }
      await batch.commit();
    }
  }

  Stream<List<QueryDocumentSnapshot<Map<String, dynamic>>>> watchOrders() =>
      _db
          .collection('orders')
          .where('userId', isEqualTo: _uid)
          .orderBy('createdAt', descending: true)
          .snapshots()
          .map((snapshot) => snapshot.docs);

  Stream<List<QueryDocumentSnapshot<Map<String, dynamic>>>> watchAllOrders() =>
      _db
          .collection('orders')
          .orderBy('createdAt', descending: true)
          .snapshots()
          .map((snapshot) => snapshot.docs);

  Stream<List<QueryDocumentSnapshot<Map<String, dynamic>>>> watchWalletHistory() =>
      _db
          .collection('users')
          .doc(_uid)
          .collection('walletTransactions')
          .orderBy('createdAt', descending: true)
          .snapshots()
          .map((snapshot) => snapshot.docs);

  Future<String> createCardOrder(
    List<Map<String, dynamic>> items,
    String deliveryAddress,
  ) async {
    _requireStripeKey();
    final result = await _functions.httpsCallable('createCardOrder').call({
      'items': items,
      'deliveryAddress': deliveryAddress,
    });
    final data = Map<String, dynamic>.from(result.data as Map);
    final clientSecret = data['clientSecret'] as String?;
    final orderId = data['orderId'] as String?;
    if (clientSecret == null || orderId == null) {
      throw StateError('The payment service returned an invalid response.');
    }
    try {
      await _presentPaymentSheet(clientSecret);
    } catch (paymentError) {
      try {
        await _functions.httpsCallable('cancelCardOrder').call({'orderId': orderId});
      } catch (cancelError) {
        throw StateError(
          'Payment did not complete ($paymentError), and the pending order '
          'could not be cancelled ($cancelError).',
        );
      }
      rethrow;
    }
    return orderId;
  }

  Future<String> createCashOrder(
    List<Map<String, dynamic>> items,
    String deliveryAddress,
  ) async {
    final result = await _functions.httpsCallable('createCashOrder').call({
      'items': items,
      'deliveryAddress': deliveryAddress,
    });
    final data = Map<String, dynamic>.from(result.data as Map);
    final orderId = data['orderId'] as String?;
    if (orderId == null) throw StateError('The order service returned no order ID.');
    return orderId;
  }

  Future<String> createWalletOrder(
    List<Map<String, dynamic>> items,
    String deliveryAddress,
  ) async {
    final result = await _functions.httpsCallable('createWalletOrder').call({
      'items': items,
      'deliveryAddress': deliveryAddress,
    });
    final data = Map<String, dynamic>.from(result.data as Map);
    final orderId = data['orderId'] as String?;
    if (orderId == null) throw StateError('The order service returned no order ID.');
    return orderId;
  }

  Future<void> topUpWallet(int amountCents) async {
    _requireStripeKey();
    final result = await _functions.httpsCallable('createWalletTopUp').call({
      'amountCents': amountCents,
    });
    final data = Map<String, dynamic>.from(result.data as Map);
    final clientSecret = data['clientSecret'] as String?;
    if (clientSecret == null) {
      throw StateError('The payment service returned no payment details.');
    }
    await _presentPaymentSheet(clientSecret);
  }

  Future<void> _presentPaymentSheet(String clientSecret) async {
    await Stripe.instance.initPaymentSheet(
      paymentSheetParameters: SetupPaymentSheetParameters(
        paymentIntentClientSecret: clientSecret,
        merchantDisplayName: 'Foody',
        returnURL: 'foody://stripe-redirect',
      ),
    );
    await Stripe.instance.presentPaymentSheet();
  }

  void _requireStripeKey() {
    const key = String.fromEnvironment('STRIPE_PUBLISHABLE_KEY');
    if (key.isEmpty) {
      throw StateError(
        'Card payments are not configured. Run with STRIPE_PUBLISHABLE_KEY.',
      );
    }
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      throw UnsupportedError('Card payments are supported on iOS and Android.');
    }
  }

  Future<bool> isAdmin() async {
    final result = await _auth.currentUser!.getIdTokenResult(true);
    return result.claims?['admin'] == true;
  }

  Future<void> updateProfile({required String name}) async {
    final user = _auth.currentUser;
    if (user == null) throw StateError('Sign in to continue.');
    final normalizedName = name.trim();
    if (normalizedName.isEmpty) throw ArgumentError('Name cannot be empty.');
    await user.updateDisplayName(normalizedName);
    await _db.collection('users').doc(user.uid).set({
      'displayName': normalizedName,
      'email': user.email,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Future<void> saveProduct(FoodProduct product) async {
    if (product.name.trim().isEmpty || product.priceCents <= 0) {
      throw ArgumentError('Enter a product name and a price greater than zero.');
    }
    final data = {...product.toMap(), 'updatedAt': FieldValue.serverTimestamp()};
    if (product.id.isEmpty) {
      await _products.add(data);
    } else {
      await _products.doc(product.id).set(data, SetOptions(merge: true));
    }
  }

  Future<void> deleteProduct(String productId) =>
      _products.doc(productId).delete();

  Future<void> updateOrderStatus(String orderId, String status) async {
    await _functions.httpsCallable('setOrderStatus').call({
      'orderId': orderId,
      'status': status,
    });
  }
}
