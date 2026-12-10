import 'package:flutter_test/flutter_test.dart';
import 'package:foody/models/food_product.dart';

void main() {
  test('FoodProduct reads Firestore price in cents and serializes inventory', () {
    final product = FoodProduct.fromMap('salad-1', {
      'name': 'Special Salad',
      'description': 'Fresh vegetables',
      'category': 'Salad',
      'imageAsset': 'images/salad3.png',
      'priceCents': 1299,
      'isActive': true,
    });

    expect(product.id, 'salad-1');
    expect(product.price, 12.99);
    expect(product.isActive, isTrue);
    expect(product.toMap(), {
      'name': 'Special Salad',
      'description': 'Fresh vegetables',
      'category': 'Salad',
      'imageAsset': 'images/salad3.png',
      'priceCents': 1299,
      'isActive': true,
    });
  });

  test('FoodProduct defaults missing optional inventory fields safely', () {
    final product = FoodProduct.fromMap('legacy-item', {'name': 'Legacy item'});

    expect(product.description, isEmpty);
    expect(product.category, 'Other');
    expect(product.priceCents, 0);
    expect(product.isActive, isTrue);
  });
}
