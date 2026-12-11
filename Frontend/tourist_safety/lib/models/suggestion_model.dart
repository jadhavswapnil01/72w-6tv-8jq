// lib/models/suggestion_model.dart
class SuggestionModel {
  final String imageUrl;
  final String title;
  final String description;
  final String? placeId;
  final String? city;
  final double? latitude;
  final double? longitude;
  final double? rating;
  final List<String>? types;
  final String? photoName; // Places (New) photo name; the image is fetched with PlacesClient.photoHeaders

  SuggestionModel({
    required this.imageUrl,
    required this.title,
    required this.description,
    this.placeId,
    this.city,
    this.latitude,
    this.longitude,
    this.rating,
    this.types,
    this.photoName,
  });

  Map<String, dynamic> toJson() {
    return {
      'imageUrl': imageUrl,
      'title': title,
      'description': description,
      'placeId': placeId,
      'city': city,
      'latitude': latitude,
      'longitude': longitude,
      'rating': rating,
      'types': types,
      'photoName': photoName,
    };
  }

  factory SuggestionModel.fromJson(Map<String, dynamic> json) {
    return SuggestionModel(
      imageUrl: json['imageUrl'] ?? '',
      title: json['title'] ?? '',
      description: json['description'] ?? '',
      placeId: json['placeId'],
      city: json['city'],
      latitude: json['latitude']?.toDouble(),
      longitude: json['longitude']?.toDouble(),
      rating: json['rating']?.toDouble(),
      types: json['types'] != null ? List<String>.from(json['types']) : null,
      photoName: json['photoName'],
    );
  }
}