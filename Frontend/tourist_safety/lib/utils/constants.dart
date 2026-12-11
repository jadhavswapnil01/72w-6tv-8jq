// lib/utils/constants.dart
class AppConstants {
  static const String appName = 'Saarthi';
  static const String tagline = 'आपका सुरक्षित साथी';

  // Registration Steps
  static const List<String> registrationSteps = [
    'Personal Info',
    'Trip Itinerary',
    'AI Suggestions',
    'Emergency Info',
    'Complete Setup'
  ];

  // API Configuration
  static const Duration requestTimeout = Duration(seconds: 30);

  // Database Configuration
  static const String databaseName = 'tourist_safety.db';
  
  // App Settings Keys
  static const String settingFirstLaunch = 'first_launch';
  static const String settingThemeMode = 'theme_mode';
  static const String settingLanguage = 'language';
  static const String settingNotifications = 'notifications_enabled';
  
  // Emergency Settings
  static const int sosCountdownSeconds = 5;
  static const int locationUpdateIntervalSeconds = 30;
  static const double proximityAlertDefaultMeters = 100.0;
  
  // Map Settings
  static const double defaultMapZoom = 14.0;
  static const double minMapZoom = 3.0;
  static const double maxMapZoom = 20.0;
  
  // Validation Constants
  static const int minNameLength = 2;
  static const int maxNameLength = 50;
  static const int otpLength = 6;
  static const int phoneNumberLength = 10;
  
  // Error Messages
  static const String networkErrorMessage = 'Please check your internet connection and try again.';
  static const String serverErrorMessage = 'Something went wrong. Please try again later.';
  static const String validationErrorMessage = 'Please check your input and try again.';
  
  // Success Messages
  static const String registrationSuccessMessage = 'Account created successfully!';
  static const String loginSuccessMessage = 'Welcome back!';
  static const String profileUpdateSuccessMessage = 'Profile updated successfully!';
  
  // File Paths
  static const String mapStylePath = 'assets/map_style.json';
  static const String fontsPath = 'assets/fonts/';
  static const String imagesPath = 'assets/images/';
}