// lib/models/user_model.dart

class UserModel {
  String? id;
  String? fullName;
  String? email;
  String? phoneNumber;
  String? profileImagePath;
  String? gender;
  String? ageGroup;
  String? tourType;
  String? nationality;
  String? bleHash;
  DateTime? createdAt;
  bool isVerified;

  // Added fields for Step 2
  String? documentType;
  String? documentNumber;
  String? documentImagePath;

  UserModel({
    this.id,
    this.fullName,
    this.email,
    this.phoneNumber,
    this.profileImagePath,
    this.gender,
    this.ageGroup,
    this.tourType,
    this.nationality,
    this.createdAt,
    this.isVerified = false,
    this.bleHash,
    // Added to constructor
    this.documentType,
    this.documentNumber,
    this.documentImagePath,
  });

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'fullName': fullName,
      'email': email,
      'phoneNumber': phoneNumber,
      'profileImagePath': profileImagePath,
      'gender': gender,
      'ageGroup': ageGroup,
      'tourType': tourType,
      'nationality': nationality,
      'createdAt': createdAt?.toIso8601String(),
      'isVerified': isVerified,
      'bleHash': bleHash,
      'documentType': documentType,
      'documentNumber': documentNumber,
      'documentImagePath': documentImagePath,
    };
  }

  factory UserModel.fromJson(Map<String, dynamic> json) {
    return UserModel(
      id: json['id'],
      fullName: json['fullName'],
      email: json['email'],
      phoneNumber: json['phoneNumber'],
      profileImagePath: json['profileImagePath'],
      gender: json['gender'],
      ageGroup: json['ageGroup'],
      tourType: json['tourType'],
      nationality: json['nationality'],
      createdAt: json['createdAt'] != null ? DateTime.parse(json['createdAt']) : null,
      isVerified: json['isVerified'] ?? false,
      bleHash: json['bleHash'],
      documentType: json['documentType'],
      documentNumber: json['documentNumber'],
      documentImagePath: json['documentImagePath'],
    );
  }
}