import 'notification_inbox.dart';
import 'package:flutter/material.dart';
import 'app_motion.dart';
import 'app_theme.dart';
import 'app_layout.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'clinic_screen.dart';
import 'profile_screen.dart';
import 'consultation_screens.dart';
import 'patient_tools.dart';

// ---- Palette (sky blue + deep navy) ----
const _kPrimary = AppColors.brandInk;
// Sky-blue accent for text/icons on dark surfaces.
const _kPrimaryLight = AppColors.brand;
const _kAccent = AppColors.brand; // CTA
const _kBg = AppColors.canvas;
const _kSurface = Color(0xFFFFFFFF);
const _kTint = AppColors.tint;
const _kText = AppColors.ink;
const _kTextSecondary = AppColors.muted;
const _kSuccess = Color(0xFF22A06B);
const _kDanger = Color(0xFFE5484D);
const _kSuccessText = Color(0xFF14724A);
const _kDangerText = Color(0xFFB3282D);
const _kBorder = AppColors.border;

const List<Map<String, dynamic>> _kSpecialtyFilters = [
  {'label': 'All', 'icon': Icons.apps_rounded},
  {'label': 'Homeopathy', 'icon': Icons.spa_outlined},
  {'label': 'Ayurveda', 'icon': Icons.eco_outlined},
  {'label': 'General', 'icon': Icons.medical_services_outlined},
  {'label': 'Dental', 'icon': Icons.sentiment_satisfied_alt_outlined},
  {'label': 'Skin', 'icon': Icons.face_retouching_natural_outlined},
  {'label': 'Eye', 'icon': Icons.remove_red_eye_outlined},
  {'label': 'Child', 'icon': Icons.child_care_outlined},
  {'label': 'Ortho', 'icon': Icons.accessibility_new_outlined},
];

const Map<String, List<String>> _kSpecialtyKeywords = {
  'General': [
    'general',
    'physician',
    'family medicine',
    'internal medicine',
    'gp',
  ],
  'Homeopathy': ['homeopathy', 'homoeopathy', 'homeopathic', 'homoeopathic', 'homeo'],
  'Ayurveda': ['ayurveda', 'ayurvedic', 'ayurved'],
  'Dental': ['dental', 'dentist', 'orthodont', 'oral'],
  'Skin': ['skin', 'dermat'],
  'Eye': ['eye', 'ophthalm', 'optometr'],
  'Child': ['child', 'pediatric', 'paediatric', 'pedo'],
  'Ortho': ['orthoped', 'orthopaed'],
};

String _fmtHour(int h) {
  final h12 = h % 12 == 0 ? 12 : h % 12;
  final suffix = h >= 12 && h < 24 ? 'PM' : 'AM';
  return '$h12:00 $suffix';
}

// A common view model for public clinic documents and local review fixtures.
class _ClinicPreview {
  final String id;
  final Map<String, dynamic> _data;
  const _ClinicPreview(this.id, this._data);
  dynamic operator [](String key) => _data[key];
  Map<String, dynamic> data() => _data;
}

const _reviewClinics = <_ClinicPreview>[
  _ClinicPreview('review-clinic', {
    'name': 'Sample Clinic', 'doctor': 'Dr. Alex Demo',
    'specialty': 'General Physician', 'location': 'Sample location',
    'timing': '9:00 AM – 6:00 PM', 'openHour': 0, 'closeHour': 24,
    'consultationFee': 500, 'bookingFee': 19, 'queueCount': 3, 'nowServing': 2,
  }),
];

class HomeScreen extends StatefulWidget {
  final String phone;
  final VoidCallback? onProfileTap;

  final bool reviewMode;
  final VoidCallback? onReviewChat;
  final ValueChanged<String>? onReviewBooked;
  const HomeScreen({super.key, required this.phone, this.onProfileTap,
    this.reviewMode = false, this.onReviewChat, this.onReviewBooked});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _activeFilter = 'All';
  late final Stream<List<_ClinicPreview>> _clinics = widget.reviewMode
      ? Stream.value(_reviewClinics)
      : FirebaseFirestore.instance.collection('clinic').where('active', isEqualTo: true)
          .snapshots().map((snapshot) => snapshot.docs
              .map((doc) => _ClinicPreview(doc.id, doc.data())).toList());

  String _getGreeting() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good morning';
    if (hour < 17) return 'Good afternoon';
    return 'Good evening';
  }

  bool _isOpenNow(int openHour, int closeHour) {
    final hour = DateTime.now().hour;
    return openHour <= closeHour ? hour >= openHour && hour < closeHour : hour >= openHour || hour < closeHour;
  }

  void _handleProfileTap() {
    if (widget.onProfileTap != null) {
      widget.onProfileTap!();
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ProfileScreen(phone: widget.phone),
      ),
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final scaffoldBg = isDark ? theme.scaffoldBackgroundColor : _kBg;
    final cardColor = isDark ? theme.cardColor : _kSurface;
    final textColor = isDark ? theme.colorScheme.onSurface : _kText;
    final subTextColor = isDark ? Colors.grey.shade400 : _kTextSecondary;
    final chipTextColor = isDark ? Colors.grey.shade300 : _kTextSecondary;
    final accent = isDark ? _kPrimaryLight : _kPrimary;
    final shadowColor = isDark
        ? Colors.black.withValues(alpha: 0.4)
        : _kPrimary.withValues(alpha: 0.04);

    // Search bar: translucent glass on dark, white card on light.
    final searchFill =
        isDark ? theme.cardColor : cardColor;
    final searchText = isDark ? Colors.white : textColor;
    final searchHint = isDark ? Colors.white70 : subTextColor;
    final searchIcon = isDark ? Colors.white : _kPrimary;

    return Scaffold(
      backgroundColor: scaffoldBg,
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            // ---- Header ----
            SliverToBoxAdapter(
              child: AppBrandHeader(child: Container(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [AppColors.brand, AppColors.brand],
                  ),
                  borderRadius: BorderRadius.only(
                    bottomLeft: Radius.circular(24),
                    bottomRight: Radius.circular(24),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'DocQue',
                          style: TextStyle(
                            color: AppColors.ink,
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const Spacer(),
                        if (!widget.reviewMode) const NotificationInboxButton(),
                        GestureDetector(
                          onTap: _handleProfileTap,
                          child: SizedBox(
                            width: 48, height: 48,
                            child: Tooltip(
                            message: 'My Profile',
                            child: CircleAvatar(
                              backgroundColor: Colors.white,
                              radius: 18,
                              child: Icon(Icons.person_outline_rounded, color: AppColors.brandInk),
                            ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      _getGreeting(),
                      style: TextStyle(
                        color: AppColors.ink.withValues(alpha: 0.9),
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Find your doctor.',
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Container(
                      decoration: BoxDecoration(
                        color: searchFill,
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: isDark
                            ? null
                            : [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.03),
                                  blurRadius: 16,
                                  offset: const Offset(0, 6),
                                ),
                              ],
                      ),
                      child: TextField(
                        controller: _searchController,
                        style: TextStyle(color: searchText, fontSize: 14),
                        cursorColor: searchIcon,
                        onChanged: (value) =>
                            setState(() => _searchQuery = value),
                        decoration: InputDecoration(
                          hintText: 'Search doctors or clinics',
                          hintStyle: TextStyle(color: searchHint),
                          prefixIcon: Icon(Icons.search, color: searchIcon),
                          suffixIcon: _searchQuery.isEmpty
                              ? null
                              : MotionPress(child: IconButton(
                                  icon: Icon(Icons.clear, color: searchHint),
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() => _searchQuery = '');
                                  },
                                )),
                          filled: true,
                          fillColor: searchFill,
                          contentPadding:
                              const EdgeInsets.symmetric(vertical: 12),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16),
                            borderSide: BorderSide.none,
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16),
                            borderSide: BorderSide.none,
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              )),
            ),

            if (widget.reviewMode) const SliverToBoxAdapter(
              child: Padding(padding: EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: Text('Review mode · sample data · no payments')),
            ),
            if (!widget.reviewMode) const SliverToBoxAdapter(child: CurrentAppointmentCard()),
            SliverToBoxAdapter(child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Material(color: Theme.of(context).colorScheme.surface,
                borderRadius: BorderRadius.circular(18),
                child: ListTile(
                  leading: const Icon(Icons.chat_bubble_outline_rounded, color: AppColors.brandInk),
                  title: const Text('Consult a doctor online', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('Private text chat · pay after acceptance'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    if (widget.reviewMode) {
                      widget.onReviewChat?.call();
                      return;
                    }
                    Navigator.push(context, MaterialPageRoute(builder: (_) => const ConsultationHub()));
                  },
                )),
            )),
            // ---- Specialty quick filters ----
            SliverToBoxAdapter(
              child: SizedBox(
                height: 94,
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 6),
                  scrollDirection: Axis.horizontal,
                  itemCount: _kSpecialtyFilters.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 12),
                  itemBuilder: (context, index) {
                    final item = _kSpecialtyFilters[index];
                    final label = item['label'] as String;
                    final isActive = _activeFilter == label;
                    return GestureDetector(
                      onTap: () {
                        setState(() {
                          _activeFilter = isActive ? 'All' : label;
                        });
                      },
                      child: Column(
                        children: [
                          AnimatedContainer(
                            duration: motionReduced(context) ? Duration.zero : const Duration(milliseconds: 180),
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: isActive
                                  ? AppColors.brand
                                  : (isDark ? Colors.transparent : _kTint),
                              borderRadius: BorderRadius.circular(16),
                              border: isActive || !isDark
                                  ? null
                                  : Border.all(color: Colors.grey.shade700),
                            ),
                            child: Icon(
                              item['icon'] as IconData,
                              color: isActive ? AppColors.ink : accent,
                              size: 24,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: isActive
                                  ? FontWeight.bold
                                  : FontWeight.w500,
                              color: isActive ? accent : chipTextColor,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),

            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                child: Text(
                  (_searchQuery.isEmpty && _activeFilter == 'All')
                      ? 'Nearby Clinics'
                      : 'Search Results',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: textColor,
                  ),
                ),
              ),
            ),

            // ---- Clinic list ----
            StreamBuilder<List<_ClinicPreview>>(
              stream: _clinics,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.wifi_off, color: subTextColor, size: 48),
                            const SizedBox(height: 16),
                            Text(
                              'Unable to load clinics. Check your connection.',
                              style:
                                  TextStyle(color: subTextColor, fontSize: 16),
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }

                // Skeleton cards instead of a lone spinner.
                if (!snapshot.hasData) {
                  return SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                    sliver: SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, index) => _SkeletonCard(
                          cardColor: cardColor,
                          isDark: isDark,
                          shadowColor: shadowColor,
                        ),
                        childCount: 3,
                      ),
                    ),
                  );
                }

                final allClinics = snapshot.data!;
                final query = _searchQuery.trim().toLowerCase();
                final activeKeywords = _kSpecialtyKeywords[_activeFilter];

                final filteredClinics = allClinics.where((clinic) {
                  final name =
                      (clinic['name'] ?? '').toString().toLowerCase();
                  final doctor =
                      (clinic['doctor'] ?? '').toString().toLowerCase();
                  final specialty =
                      "${clinic.data()['specialty'] ?? ''} ${clinic.data()['systemOfMedicine'] ?? ''}".toLowerCase();
                  final location =
                      (clinic['location'] ?? '').toString().toLowerCase();

                  final matchesText = query.isEmpty ||
                      name.contains(query) ||
                      doctor.contains(query) ||
                      specialty.contains(query) ||
                      location.contains(query);

                  final matchesFilter = activeKeywords == null ||
                      activeKeywords.any((kw) => specialty.contains(kw));

                  return matchesText && matchesFilter;
                }).toList();

                if (filteredClinics.isEmpty) {
                  final emptyMessage = query.isNotEmpty
                      ? 'No results for "$_searchQuery"'
                      : (_activeFilter != 'All'
                          ? 'No clinics match "$_activeFilter"'
                          : 'No clinics available');

                  return SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.search_off,
                              color: subTextColor,
                              size: 64,
                            ),
                            const SizedBox(height: 16),
                            Text(
                              emptyMessage,
                              style: TextStyle(
                                color: subTextColor,
                                fontSize: 16,
                              ),
                              textAlign: TextAlign.center,
                            ),
                            if (_activeFilter != 'All' ||
                                _searchQuery.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              MotionPress(child: TextButton(
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() {
                                    _searchQuery = '';
                                    _activeFilter = 'All';
                                  });
                                },
                                child: Text(
                                  'Clear filters',
                                  style: TextStyle(color: accent),
                                ),
                              )),
                            ],
                          ],
                        ),
                      ),
                    ),
                  );
                }

                return SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final clinic = filteredClinics[index];
                        final clinicData =
                            (clinic.data() as Map<String, dynamic>?) ?? {};
                        final openHour =
                            ((clinic['openHour'] ?? 9) as num).toInt();
                        final closeHour =
                            ((clinic['closeHour'] ?? 18) as num).toInt();
                        final consultationFee =
                            (clinicData['consultationFee'] ?? 0) as num;
                        final bookingFee =
                            (clinicData['bookingFee'] ?? 19) as num;

                        // Optional live-queue fields. Rename to match what
                        // your staff dashboard actually writes.
                        final queueCount =
                            (clinicData['queueCount'] as num?)?.toInt();
                        final nowServing =
                            (clinicData['nowServing'] as num?)?.toInt();

                        return _ClinicCard(
                          name: clinic['name'] ?? '',
                          doctor: clinic['doctor'] ?? '',
                          specialty: clinic['specialty'] ?? '',
                          location: clinic['location'] ?? '',
                          timing: clinic['timing'] ?? '',
                          isOpen: _isOpenNow(openHour, closeHour),
                          openHour: openHour,
                          queueCount: queueCount,
                          nowServing: nowServing,
                          cardColor: cardColor,
                          textColor: textColor,
                          subTextColor: subTextColor,
                          shadowColor: shadowColor,
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => ClinicScreen(
                                  phone: widget.phone,
                                  reviewMode: widget.reviewMode,
                                  onReviewBooked: widget.onReviewBooked,
                                  clinicName: clinic['name'] ?? '',
                                  doctorName: clinic['doctor'] ?? '',
                                  specialty: clinic['specialty'] ?? '',
                                  location: clinic['location'] ?? '',
                                  timing: clinic['timing'] ?? '',
                                  clinicId: clinic.id,
                                  openHour: openHour,
                                  closeHour: closeHour,
                                  consultationFee: consultationFee.toInt(),
                                  bookingFee: bookingFee.toInt(),
                                ),
                              ),
                            );
                          },
                        );
                      },
                      childCount: filteredClinics.length,
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _ClinicCard extends StatelessWidget {
  final String name;
  final String doctor;
  final String specialty;
  final String location;
  final String timing;
  final bool isOpen;
  final int openHour;
  final int? queueCount;
  final int? nowServing;
  final Color cardColor;
  final Color textColor;
  final Color subTextColor;
  final Color shadowColor;
  final VoidCallback onTap;

  const _ClinicCard({
    required this.name,
    required this.doctor,
    required this.specialty,
    required this.location,
    required this.timing,
    required this.isOpen,
    required this.openHour,
    required this.queueCount,
    required this.nowServing,
    required this.cardColor,
    required this.textColor,
    required this.subTextColor,
    required this.shadowColor,
    required this.onTap,
  });

  String _initials(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return '?';
    final parts = trimmed.split(RegExp(r'\s+'));
    if (parts.length == 1) return parts[0].substring(0, 1).toUpperCase();
    return (parts[0].substring(0, 1) + parts[1].substring(0, 1)).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = isDark ? _kPrimaryLight : _kPrimary;
    final chipBg = isDark ? Colors.grey.shade800 : _kTint;
    final chipText = isDark ? Colors.grey.shade300 : _kPrimary;
    final statusColor = isOpen ? _kSuccess : _kDanger;
    // Lighter text on dark so the chip stays readable.
    final statusTextColor = isOpen
        ? (isDark ? const Color(0xFF4ADE9B) : _kSuccessText)
        : (isDark ? const Color(0xFFFF8A8E) : _kDangerText);
    final showQueue = isOpen && queueCount != null;

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: shadowColor,
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Material(
        color: cardColor,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Ink(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: isDark ? Colors.grey.shade800 : _kBorder,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [AppColors.tint, AppColors.tint],
                        ),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Center(
                        child: Text(
                          _initials(doctor.isNotEmpty ? doctor : name),
                          style: const TextStyle(
                            color: AppColors.ink,
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: textColor,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            doctor,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              color: accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (specialty.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: chipBg,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  specialty,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: chipText,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: statusColor,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            isOpen ? 'Open' : 'Closed',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: statusTextColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                // ---- Live queue (the differentiator) ----
                if (showQueue) ...[
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    runSpacing: 4,
                    children: [
                      _Pulse(
                        child: Container(
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(
                            color: _kSuccess,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        queueCount == 0
                            ? 'No wait · Queue live'
                            : '$queueCount waiting',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: textColor,
                        ),
                      ),
                      if (nowServing != null) ...[
                        Text(
                          '  ·  Now serving #$nowServing',
                          style: TextStyle(fontSize: 13, color: subTextColor),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 10),
                ],

                Row(children: [
                  Icon(Icons.location_on_outlined, color: subTextColor, size: 15),
                  const SizedBox(width: 5),
                  Expanded(child: Text(location,
                    style: TextStyle(color: subTextColor, fontSize: 12),
                    maxLines: 2, overflow: TextOverflow.ellipsis)),
                ]),
                const SizedBox(height: 5),
                Row(children: [
                  Icon(Icons.access_time_rounded, color: subTextColor, size: 15),
                  const SizedBox(width: 5),
                  Expanded(child: Text(timing,
                    style: TextStyle(color: subTextColor, fontSize: 12),
                    maxLines: 2, overflow: TextOverflow.ellipsis)),
                ]),
                const SizedBox(height: 12),

                // Open: sky-blue action. Closed: quiet outlined button with the
                // reopening time, so it doesn't look like a normal booking.
                Align(
                  alignment: Alignment.centerRight,
                  child: isOpen
                      ? MotionPress(child: ElevatedButton(
                          onPressed: onTap,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _kAccent,
                            foregroundColor: _kText,
                            elevation: 0,
                            minimumSize: const Size(48, 48),
                            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          child: const Text(
                            'Book appointment',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ))
                      : MotionPress(child: OutlinedButton(
                          onPressed: onTap,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: accent,
                            side: BorderSide(color: accent.withValues(alpha: 0.6)),
                            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          child: Text(
                            'Closed · Opens ${_fmtHour(openHour)}',
                            style:
                                const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        )),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Gently fades its child in and out (live dot, skeleton shimmer).
class _Pulse extends StatefulWidget {
  final Widget child;
  const _Pulse({required this.child});

  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  late final Animation<double> _opacity =
      Tween<double>(begin: 0.35, end: 1.0).animate(
    CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (motionReduced(context)) { _controller.stop(); _controller.value = 1; }
    else if (!_controller.isAnimating) { _controller.repeat(reverse: true); }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FadeTransition(opacity: _opacity, child: widget.child);
}

class _SkeletonCard extends StatelessWidget {
  final Color cardColor;
  final bool isDark;
  final Color shadowColor;

  const _SkeletonCard({
    required this.cardColor,
    required this.isDark,
    required this.shadowColor,
  });

  @override
  Widget build(BuildContext context) {
    final block = isDark ? Colors.grey.shade800 : _kTint;

    Widget bar(double w, double h) => Container(
          width: w,
          height: h,
          decoration: BoxDecoration(
            color: block,
            borderRadius: BorderRadius.circular(6),
          ),
        );

    return _Pulse(
      child: Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: cardColor,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: isDark ? Colors.grey.shade800 : _kBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: block,
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                const SizedBox(width: 10),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    bar(140, 14),
                    const SizedBox(height: 8),
                    bar(100, 12),
                    const SizedBox(height: 8),
                    bar(70, 10),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 18),
            bar(double.infinity, 12),
            const SizedBox(height: 14),
            Container(
              height: 44,
              decoration: BoxDecoration(
                color: block,
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ],
        ),
      ),
    );
  }
}