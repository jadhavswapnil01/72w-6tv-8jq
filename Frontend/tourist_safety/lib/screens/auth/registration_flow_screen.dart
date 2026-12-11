// lib/screens/auth/registration_flow_screen.dart
import 'package:go_router/go_router.dart';
import 'package:tourist_safety/app/routes.dart';
import 'package:tourist_safety/screens/auth/registration_chrome.dart';
import 'package:tourist_safety/app/auth_state.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/models/user_model.dart';
import 'package:tourist_safety/features/auth/screens/registration_step1_screen.dart';
import 'package:tourist_safety/features/privacy/consent_copy.dart';
import 'package:tourist_safety/itenarary.dart';
import 'package:tourist_safety/screens/auth/ai_suggestions_with_dates_screen.dart';
import 'package:tourist_safety/emergency.dart';
import 'package:tourist_safety/screens/auth/registration_final_screen.dart';
import 'package:tourist_safety/services/database_service.dart';
import 'package:tourist_safety/services/tour_service.dart';
class RegistrationFlowScreen extends StatefulWidget {
  const RegistrationFlowScreen({super.key});

  @override
  State<RegistrationFlowScreen> createState() => _RegistrationFlowScreenState();
}

class _RegistrationFlowScreenState extends State<RegistrationFlowScreen> {
  late final PageController _pageController;
  late final UserModel _userModel;
  
  final DatabaseService _dbService = DatabaseService();
  
  int _currentPage = 0;
  
  // Store collected data
  List<Map<String, dynamic>> _itineraryDestinations = [];
  List<Map<String, dynamic>> _emergencyContacts = [];
  List<String> _medicalConditions = [];
  List<Map<String, dynamic>> _medicalDocuments = [];
  Map<String, bool> _userConsent = ConsentCopy.allOff();

  static const int _pageCount = 5; // pages 0..4
  bool _loaded = false;            // draft restore finished
  bool _registrationBusy = false;  // account creation in progress: Back is blocked

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    _userModel = UserModel(id: DateTime.now().millisecondsSinceEpoch.toString());
    _loadExistingData();
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _loadExistingData() async {
    try {
      final existingUser = await _dbService.getUserProfile();
      if (existingUser != null && !existingUser.isVerified && existingUser.id != null) {
        final id = existingUser.id!;
        final destinations = await _dbService.getDestinations(id);
        final contacts = await _dbService.getEmergencyContacts(id);
        final conditions = await _dbService.getMedicalConditions(id);
        if (!mounted) return;
        setState(() {
          _userModel.id = id;
          _userModel.fullName = existingUser.fullName;
          _userModel.email = existingUser.email;
          _userModel.phoneNumber = existingUser.phoneNumber;
          _userModel.profileImagePath = existingUser.profileImagePath;
          _userModel.gender = existingUser.gender;
          _userModel.ageGroup = existingUser.ageGroup;
          _userModel.tourType = existingUser.tourType;
          _userModel.nationality = existingUser.nationality;
          _itineraryDestinations = destinations;
          _emergencyContacts = contacts;
          _medicalConditions =
              conditions.map((c) => c['condition_name'] as String).toList();
        });
      }
    } catch (e) {
      debugPrint('Error loading existing data: $e');
    } finally {
      if (mounted) setState(() => _loaded = true);
    }
  }

  void _updateMedicalDocuments(List<Map<String, dynamic>> documents) {
    setState(() {
      _medicalDocuments = documents;
    });
  }

  Future<void> _saveCurrentData() async {
    try {
      await _dbService.saveUserProfile(_userModel);
      
      // Save destinations
      for (int i = 0; i < _itineraryDestinations.length; i++) {
        final dest = _itineraryDestinations[i];
        await _dbService.saveDestination(
          id: dest['id'] ?? DateTime.now().millisecondsSinceEpoch.toString(),
          userId: _userModel.id!,
          name: dest['name'],
          latitude: dest['latitude'],
          longitude: dest['longitude'],
          dateRangeStart: dest['date_range_start'],
          dateRangeEnd: dest['date_range_end'],
          city: dest['city'],
          placeId: dest['place_id'],
          isAiSuggestion: dest['is_ai_suggestion'] ?? false,
          orderIndex: i,
        );
      }
    } catch (e) {
      debugPrint('Error saving data: $e');
    }
  }

  Future<void> _goToPage(int page) async {
    if (_registrationBusy) return;
    await _saveCurrentData();
    if (!mounted) return;
    setState(() => _currentPage = page);
    await _pageController.animateToPage(
      page,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
    );
  }

  Future<void> _onNext() async {
    if (_registrationBusy || _currentPage >= _pageCount - 1) return;
    await _goToPage(_currentPage + 1);
  }

  Future<void> _onBack() async {
    if (_registrationBusy || _currentPage == 0) return;
    await _goToPage(_currentPage - 1);
  }

  void _updateItinerary(List<Map<String, dynamic>> destinations) {
    setState(() {
      _itineraryDestinations = destinations;
    });
  }

  void _updateEmergencyContacts(List<Map<String, dynamic>> contacts) {
    setState(() {
      _emergencyContacts = contacts;
    });
  }

  void _updateMedicalConditions(List<String> conditions) {
    setState(() {
      _medicalConditions = conditions;
    });
  }

  void _updateConsent(Map<String, bool> consent) {
    setState(() {
      _userConsent = consent;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return PopScope(
      canPop: _currentPage == 0 && !_registrationBusy,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _onBack();
      },
      child: Scaffold(
        body: RegistrationNav(
          back: () {
            if (_currentPage > 0) {
              _onBack();
            } else if (!_registrationBusy) {
              context.canPop() ? context.pop() : context.go(Routes.welcome);
            }
          },
          child: PageView(
          controller: _pageController,
          physics: const NeverScrollableScrollPhysics(),
          onPageChanged: (index) => setState(() => _currentPage = index),
          children: [
            // 1 Personal info
            RegistrationStep1Screen(userModel: _userModel, onNext: _onNext),

            // 2 Trip & itinerary
            TripItineraryScreen(
              onNext: _onNext,
              initialDestinations: _itineraryDestinations,
              onDestinationsUpdated: _updateItinerary,
            ),

            // 3 AI suggestions
            AiSuggestionsWithDatesScreen(
              onNext: _onNext,
              itineraryDestinations: _itineraryDestinations,
              onDestinationsUpdated: _updateItinerary,
            ),

            // 4 Health & emergency
            EmergencyInfoScreen(
              onNext: _onNext,
              initialEmergencyContacts: _emergencyContacts,
              initialMedicalConditions: _medicalConditions,
              initialConsent: _userConsent,
              initialMedicalDocuments: _medicalDocuments,
              onEmergencyContactsUpdated: _updateEmergencyContacts,
              onMedicalConditionsUpdated: _updateMedicalConditions,
              onConsentUpdated: _updateConsent,
              onMedicalDocumentsUpdated: _updateMedicalDocuments,
            ),

            // 5 Verify & create account
            RegistrationFinalScreen(
              userModel: _userModel,
              emergencyContacts: _emergencyContacts,
              medicalConditions: _medicalConditions,
              itineraryDestinations: _itineraryDestinations,
              consent: _userConsent,
              medicalDocuments: _medicalDocuments,
              onGoToStart: () => _goToPage(0),
              onBusyChanged: (busy) {
                if (mounted) setState(() => _registrationBusy = busy);
              },
              onRegistrationComplete: () {
                TourService.markFreshLogin();
                AuthState.instance.markSignedIn();
                if (mounted) context.go(Routes.home);
              },
            ),
          ],
        ),
        ),
      ),
    );
  }
}