class FoodProduct {
  const FoodProduct({
    required this.id,
    required this.name,
    required this.description,
    required this.category,
    required this.imageAsset,
    required this.priceCents,
    this.isActive = true,
  });

  final String id;
  final String name;
  final String description;
  final String category;
  final String imageAsset;
  final int priceCents;
  final bool isActive;

  double get price => priceCents / 100;

  factory FoodProduct.fromMap(String id, Map<String, dynamic> data) {
    return FoodProduct(
      id: id,
      name: data['name'] as String? ?? '',
      description: data['description'] as String? ?? '',
      category: data['category'] as String? ?? 'Other',
      imageAsset: data['imageAsset'] as String? ?? '',
      priceCents: (data['priceCents'] as num?)?.round() ?? 0,
      isActive: data['isActive'] as bool? ?? true,
    );
  }

  Map<String, Object> toMap() => {
    'name': name,
    'description': description,
    'category': category,
    'imageAsset': imageAsset,
    'priceCents': priceCents,
    'isActive': isActive,
  };
}
