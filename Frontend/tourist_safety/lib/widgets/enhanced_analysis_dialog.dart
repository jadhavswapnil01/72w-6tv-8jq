// lib/widgets/enhanced_analysis_dialog.dart
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/widgets/app_feedback.dart';
import 'package:tourist_safety/utils/app_colors.dart';
import 'package:tourist_safety/services/medical_service.dart';
import 'package:tourist_safety/widgets/app_page.dart';
import 'package:tourist_safety/app/theme/tokens.dart';

class EnhancedAnalysisScreen extends StatefulWidget {
  final String fileHash;
  final String filename;

  const EnhancedAnalysisScreen({
    Key? key,
    required this.fileHash,
    required this.filename,
  }) : super(key: key);

  @override
  State<EnhancedAnalysisScreen> createState() => _EnhancedAnalysisScreenState();
}

class _EnhancedAnalysisScreenState extends State<EnhancedAnalysisScreen>
    with SingleTickerProviderStateMixin {
  bool _isLoading = true;
  Map<String, dynamic>? _analysis;
  String? _error;
  bool _showDoctorView = false;

  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _loadAnalysis();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadAnalysis() async {
    try {
      final result = await MedicalService().getRecordAnalysis(widget.fileHash);
      if (mounted) {
        setState(() {
          _analysis = result['analysis'];
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = AppFeedback.friendly(e, fallback: 'The analysis did not load. Try again.');
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppPage(
      title: 'Medical analysis',
      bodyBuilder: (context, inset) => Column(
        children: [
          SizedBox(height: inset.top - AppSpacing.md),
          // Top Header Section
          Container(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
            decoration: BoxDecoration(
              color: AppColors.surface, // ✅ FIX
              border: Border(bottom: BorderSide(color: AppColors.border)),
            ),
            child: Column(
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    widget.filename,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                // View Switcher
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: AppColors.inputBackground, // ✅ FIX
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: _buildViewSwitchButton(
                          'For You',
                          Icons.person_outline,
                          !_showDoctorView,
                          () => setState(() => _showDoctorView = false),
                        ),
                      ),
                      Expanded(
                        child: _buildViewSwitchButton(
                          'Medical View',
                          Icons.medical_services_outlined,
                          _showDoctorView,
                          () => setState(() => _showDoctorView = true),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Main Content Area
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32.0),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.error_outline,
                            size: 64,
                            color: AppColors.error,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'Could not load the analysis',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '$_error',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: AppColors.textSecondary),
                          ),
                          const SizedBox(height: 16),
                          ElevatedButton(
                            onPressed: _loadAnalysis,
                            child: const Text('Try again'),
                          ),
                        ],
                      ),
                    ),
                  )
                : _showDoctorView
                ? _buildDoctorView()
                : _buildPatientView(),
          ),
        ],
      ),
    );
  }

  Widget _buildViewSwitchButton(
    String label,
    IconData icon,
    bool isActive,
    VoidCallback onTap,
  ) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
        decoration: BoxDecoration(
          color: isActive ? AppColors.cardSurface : AppColors.inputBackground,
          borderRadius: BorderRadius.circular(10),
          boxShadow: isActive
              ? [
                  BoxShadow(
                    color: AppColors.primary.withValues(alpha: 0.2),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 16,
              color: isActive ? AppColors.primary : AppColors.textSecondary,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: isActive ? FontWeight.w600 : FontWeight.normal,
                color: isActive
                    ? AppColors.textPrimary
                    : AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPatientView() {
    if (_analysis == null) return const SizedBox();

    return Column(
      children: [
        Container(
          color: AppColors.cardSurface,
          child: TabBar(
            controller: _tabController,
            labelColor: AppColors.primary,
            unselectedLabelColor: AppColors.textSecondary,
            indicatorColor: AppColors.primary,
            indicatorWeight: 3,
            labelStyle: const TextStyle(fontWeight: FontWeight.w600),
            tabs: const [
              Tab(text: 'Overview'),
              Tab(text: 'Medications'),
              Tab(text: 'Health Tips'),
            ],
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [
              _buildPatientOverviewTab(),
              _buildPatientMedicationsTab(),
              _buildPatientTipsTab(),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPatientOverviewTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Simple explanation
          if (_analysis!['simple_explanation'] != null)
            _buildPatientCard(
              'What This Means',
              Icons.info_outline,
              AppColors.info,
              _analysis!['simple_explanation'],
            ),

          // Changes from history
          if (_analysis!['what_changed'] is List &&
              (_analysis!['what_changed'] as List).isNotEmpty)
            _buildPatientListCard(
              'Changes from Your Previous Records',
              Icons.history,
              AppColors.secondary,
              _analysis!['what_changed'],
            ),

          // Your progress
          if (_analysis!['your_progress'] != null)
            _buildPatientCard(
              'Your Progress',
              Icons.trending_up,
              AppColors.success,
              _analysis!['your_progress'],
            ),

          // Questions to ask doctor
          if (_analysis!['questions_to_ask_doctor'] is List &&
              (_analysis!['questions_to_ask_doctor'] as List).isNotEmpty)
            _buildPatientListCard(
              'Questions to Ask Your Doctor',
              Icons.help_outline,
              Colors.orange,
              _analysis!['questions_to_ask_doctor'],
            ),

          // Disclaimer
          if (_analysis!['disclaimer'] != null)
            _buildDisclaimerCard(_analysis!['disclaimer']),
        ],
      ),
    );
  }

  Widget _buildPatientMedicationsTab() {
    final medications = _analysis!['your_medications'];

    if (medications == null || medications is! List || medications.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32.0),
          child: Text('No medication information available'),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(20),
      itemCount: medications.length,
      itemBuilder: (context, index) {
        final med = medications[index];
        return _buildMedicationCard(med);
      },
    );
  }

  Widget _buildPatientTipsTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Precautions
          if (_analysis!['important_precautions'] is List &&
              (_analysis!['important_precautions'] as List).isNotEmpty)
            _buildPatientListCard(
              'Important Precautions',
              Icons.warning_amber_outlined,
              Colors.orange,
              _analysis!['important_precautions'],
            ),

          // Lifestyle tips
          if (_analysis!['lifestyle_tips'] is List &&
              (_analysis!['lifestyle_tips'] as List).isNotEmpty)
            _buildPatientListCard(
              'Lifestyle Tips',
              Icons.favorite_outline,
              Colors.pink,
              _analysis!['lifestyle_tips'],
            ),

          // Side effects
          if (_analysis!['potential_side_effects'] is List &&
              (_analysis!['potential_side_effects'] as List).isNotEmpty)
            _buildPatientListCard(
              'What to Watch For',
              Icons.visibility_outlined,
              Colors.purple,
              _analysis!['potential_side_effects'],
            ),

          // When to call doctor
          if (_analysis!['when_to_call_doctor'] is List &&
              (_analysis!['when_to_call_doctor'] as List).isNotEmpty)
            _buildPatientListCard(
              'When to Contact Your Doctor',
              Icons.phone_outlined,
              Colors.red,
              _analysis!['when_to_call_doctor'],
            ),
        ],
      ),
    );
  }

  Widget _buildDoctorView() {
    if (_analysis == null) return const SizedBox();

    final doctorAnalysis = _analysis!;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Document info
          _buildDoctorInfoCard(doctorAnalysis),

          // Medication changes
          if (doctorAnalysis['medication_changes'] != null)
            _buildMedicationChangesCard(doctorAnalysis['medication_changes']),

          // Test results with trends
          if (doctorAnalysis['test_results'] is List &&
              (doctorAnalysis['test_results'] as List).isNotEmpty)
            _buildTestResultsCard(doctorAnalysis['test_results']),

          // Drug interactions
          if (doctorAnalysis['drug_interactions'] is List &&
              (doctorAnalysis['drug_interactions'] as List).isNotEmpty)
            _buildDrugInteractionsCard(doctorAnalysis['drug_interactions']),

          // Comparison with history
          if (doctorAnalysis['comparison_with_history'] != null)
            _buildComparisonCard(doctorAnalysis['comparison_with_history']),

          // Red flags
          if (doctorAnalysis['red_flags'] is List &&
              (doctorAnalysis['red_flags'] as List).isNotEmpty)
            _buildRedFlagsCard(doctorAnalysis['red_flags']),
        ],
      ),
    );
  }

  // Helper widgets for patient view
  Widget _buildPatientCard(
    String title,
    IconData icon,
    Color color,
    String content,
  ) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 20),
              const SizedBox(width: 8),
              Text(
                title,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: color,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            content,
            style: TextStyle(
              fontSize: 14,
              height: 1.5,
              color: AppColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPatientListCard(
    String title,
    IconData icon,
    Color color,
    List items,
  ) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ...items.map(
            (item) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.check_circle, color: color, size: 16),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      item.toString(),
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.5,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMedicationCard(Map<String, dynamic> med) {
    final isNew = med['is_this_new']?.toString().toLowerCase() == 'yes';

    // Use the dynamic colors we created
    final bgColor = isNew ? AppColors.successSurface : AppColors.infoSurface;
    final borderColor = isNew ? AppColors.successBorder : AppColors.infoBorder;
    final textColor = isNew ? AppColors.successContent : AppColors.infoContent;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  // Slightly darker bg for the badge for contrast
                  color: isNew
                      ? AppColors.success.withValues(alpha: 0.2)
                      : AppColors.info.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  isNew ? 'NEW' : 'CURRENT',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: textColor, // Dynamic text color
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  med['name'] ?? 'Unknown Medicine',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color:
                        AppColors.textPrimary, // This is now White in Dark Mode
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _buildMedicationDetail('Why prescribed', med['why_prescribed']),
          _buildMedicationDetail('How to take', med['how_to_take']),
          _buildMedicationDetail('What to expect', med['what_to_expect']),
        ],
      ),
    );
  }

  Widget _buildMedicationDetail(String label, dynamic value) {
    if (value == null) return const SizedBox();

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value.toString(),
            style: TextStyle(fontSize: 14, color: AppColors.textPrimary),
          ),
        ],
      ),
    );
  }

  Widget _buildDisclaimerCard(String disclaimer) {
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.warningSurface, // FIXED
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.warningBorder), // FIXED
      ),
      child: Row(
        children: [
          Icon(
            Icons.info_outline,
            color: AppColors.warningContent,
            size: 20,
          ), // FIXED
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              disclaimer,
              style: TextStyle(
                fontSize: 12,
                color: AppColors.textPrimary, // Ensure text is visible
              ),
            ),
          ),
        ],
      ),
    );
  }

  // Helper widgets for doctor view
  Widget _buildDoctorInfoCard(Map<String, dynamic> analysis) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.infoSurface, // FIXED: Replaces Colors.blue.shade50
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.infoBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildInfoRow('Document Type', analysis['document_type']),
          _buildInfoRow('Patient', analysis['patient_name']),
          _buildInfoRow('Date', analysis['date']),
        ],
      ),
    );
  }

  Widget _buildInfoRow(String label, dynamic value) {
    if (value == null) return const SizedBox();

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(
              label,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value.toString(),
              style: TextStyle(color: AppColors.textPrimary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMedicationChangesCard(Map<String, dynamic> changes) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.purpleSurface, // FIXED: Replaces Colors.purple.shade50
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.purpleBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.medical_services,
                color: AppColors.purpleContent,
                size: 20,
              ), // FIXED
              const SizedBox(width: 8),
              Text(
                'Medication Changes',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textPrimary, // Ensure visible
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (changes['new_medications'] is List &&
              (changes['new_medications'] as List).isNotEmpty) ...[
            _buildChangeSection(
              'New',
              changes['new_medications'],
              AppColors.success,
            ),
          ],
          if (changes['discontinued_medications'] is List &&
              (changes['discontinued_medications'] as List).isNotEmpty) ...[
            _buildChangeSection(
              'Discontinued',
              changes['discontinued_medications'],
              AppColors.error,
            ),
          ],
          if (changes['dosage_changes'] is List &&
              (changes['dosage_changes'] as List).isNotEmpty) ...[
            _buildChangeSection(
              'Dosage Changed',
              changes['dosage_changes'],
              AppColors.warning,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildChangeSection(String label, List items, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.2),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ),
        const SizedBox(height: 8),
        ...items.map(
          (item) => Padding(
            padding: const EdgeInsets.only(left: 12, bottom: 4),
            child: Row(
              children: [
                Icon(Icons.circle, size: 6, color: color),
                const SizedBox(width: 8),
                Expanded(child: Text(item.toString())),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }

  Widget _buildTestResultsCard(List tests) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.tealSurface, // FIXED
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Test Results',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 12),
          ...tests.map((test) => _buildTestResultRow(test)),
        ],
      ),
    );
  }

  Widget _buildTestResultRow(Map<String, dynamic> test) {
    final status = test['status']?.toString() ?? 'Unknown';
    final trend = test['trend']?.toString();

    Color statusColor = Colors.grey;
    if (status.toLowerCase().contains('normal')) statusColor = Colors.green;
    if (status.toLowerCase().contains('high') ||
        status.toLowerCase().contains('low'))
      statusColor = Colors.orange;
    if (status.toLowerCase().contains('abnormal')) statusColor = Colors.red;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.cardSurface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: statusColor.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  test['test_name'] ?? 'Unknown Test',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  status,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: statusColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Result: ${test['result']}',
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              if (test['normal_range'] != null)
                Text(
                  'Normal: ${test['normal_range']}',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
            ],
          ),
          if (trend != null) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(
                  trend.toLowerCase().contains('improving')
                      ? Icons.trending_up
                      : trend.toLowerCase().contains('worsening')
                      ? Icons.trending_down
                      : Icons.trending_flat,
                  size: 16,
                  color: trend.toLowerCase().contains('improving')
                      ? Colors.green
                      : trend.toLowerCase().contains('worsening')
                      ? Colors.red
                      : Colors.grey,
                ),
                const SizedBox(width: 4),
                Text(
                  'Trend: $trend',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDrugInteractionsCard(List interactions) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.errorSurface, // FIXED: Replaces Red.shade50
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: AppColors.errorBorder,
          width: 1,
        ), // Thinner border looks better
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.warning_amber,
                color: AppColors.errorContent,
                size: 20,
              ), // FIXED
              const SizedBox(width: 8),
              Text(
                'Drug Interactions',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: AppColors.errorContent, // Match icon color
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ...interactions.map(
            (interaction) => _buildInteractionRow(interaction),
          ),
        ],
      ),
    );
  }

  Widget _buildInteractionRow(Map<String, dynamic> interaction) {
    final severity = interaction['severity']?.toString() ?? 'Unknown';
    Color severityColor = Colors.orange;
    if (severity.toLowerCase() == 'severe') severityColor = Colors.red;
    if (severity.toLowerCase() == 'mild')
      severityColor = Colors.yellow.shade700;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.cardSurface,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: severityColor.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  severity.toUpperCase(),
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: severityColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            interaction['interaction']?.toString() ?? 'Unknown interaction',
            style: const TextStyle(fontSize: 14),
          ),
          if (interaction['medications_involved'] is List) ...[
            const SizedBox(height: 4),
            Text(
              'Medications: ${(interaction['medications_involved'] as List).join(', ')}',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildComparisonCard(Map<String, dynamic> comparison) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.indigoSurface, // FIXED
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Comparison with History',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 12),
          if (comparison['changes_detected'] is List)
            ...(comparison['changes_detected'] as List).map(
              (change) =>
                  _buildComparisonItem('Change', change, Icons.compare_arrows),
            ),
          if (comparison['trends'] is List)
            ...(comparison['trends'] as List).map(
              (trend) => _buildComparisonItem('Trend', trend, Icons.show_chart),
            ),
          if (comparison['concerns'] is List)
            ...(comparison['concerns'] as List).map(
              (concern) =>
                  _buildComparisonItem('Concern', concern, Icons.warning),
            ),
        ],
      ),
    );
  }

  Widget _buildComparisonItem(String label, dynamic item, IconData icon) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: AppColors.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(item.toString(), style: const TextStyle(fontSize: 14)),
          ),
        ],
      ),
    );
  }

  Widget _buildRedFlagsCard(List redFlags) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.errorSurface, // FIXED
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.errorBorder, width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.priority_high,
                color: AppColors.errorContent,
                size: 24,
              ),
              const SizedBox(width: 8),
              Text(
                'CRITICAL FLAGS',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: AppColors.errorContent, // FIXED: Red text
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ...redFlags.map(
            (flag) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.error, color: AppColors.errorContent, size: 16),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      flag.toString(),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: AppColors
                            .textPrimary, // Body text white in dark mode
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
