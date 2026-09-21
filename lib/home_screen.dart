import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'clinic_screen.dart';
import 'profile_screen.dart';

const _kPrimary = Color(0xFF008B8B);

const List<Map<String, dynamic>> _kSpecialtyFilters = [
  {'label': 'All', 'icon': Icons.apps_rounded},
  {'label': 'General', 'icon': Icons.medical_services_outlined},
  {'label': 'Dental', 'icon': Icons.sentiment_satisfied_alt_outlined},
  {'label': 'Skin', 'icon': Icons.face_retouching_natural_outlined},
  {'label': 'Eye', 'icon': Icons.remove_red_eye_outlined},
  {'label': 'Child', 'icon': Icons.child_care_outlined},
  {'label': 'Ortho', 'icon': Icons.accessibility_new_outlined},
];

/// Maps each quick-filter chip to keywords that may appear in a clinic's
/// `specialty` field. Matching is case-insensitive.
const Map<String, List<String>> _kSpecialtyKeywords = {
  'General': [
    'general',
    'physician',
    'family medicine',
    'internal medicine',
    'gp',
  ],
  'Dental': ['dental', 'dentist', 'orthodont', 'oral'],
  'Skin': ['skin', 'dermat'],
  'Eye': ['eye', 'ophthalm', 'optometr'],
  'Child': ['child', 'pediatric', 'paediatric', 'pedo'],
  // Not just "ortho" — that would also match orthodontist (dental).
  'Ortho': ['orthoped', 'orthopaed'],
};

class HomeScreen extends StatefulWidget {
  final String phone;

  /// When provided (tab inside MainNavigationScreen), switches to Profile
  /// tab instead of pushing a new screen.
  final VoidCallback? onProfileTap;

  const HomeScreen({super.key, required this.phone, this.onProfileTap});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _activeFilter = 'All';

  String _getGreeting() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good morning';
    if (hour < 17) return 'Good afternoon';
    return 'Good evening';
  }

  bool _isOpenNow(int openHour, int closeHour) {
    final hour = DateTime.now().hour;
    return hour >= openHour && hour < closeHour;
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
    final scaffoldBg =
        isDark ? theme.scaffoldBackgroundColor : const Color(0xFFF4F6FA);
    final cardColor = theme.cardColor;
    final textColor = theme.colorScheme.onSurface;
    final subTextColor = isDark ? Colors.grey.shade400 : Colors.grey.shade600;
    final chipTextColor = isDark ? Colors.grey.shade300 : Colors.grey.shade700;
    final shadowColor = isDark
        ? Colors.black.withValues(alpha: 0.4)
        : Colors.black.withValues(alpha: 0.05);

    return Scaffold(
      backgroundColor: scaffoldBg,
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            // ---- Header ----
            SliverToBoxAdapter(
              child: Container(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
                decoration: const BoxDecoration(
                  color: _kPrimary,
                  borderRadius: BorderRadius.only(
                    bottomLeft: Radius.circular(28),
                    bottomRight: Radius.circular(28),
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
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        GestureDetector(
                          onTap: _handleProfileTap,
                          child: const Tooltip(
                            message: 'My Profile',
                            child: CircleAvatar(
                              backgroundColor: Colors.white,
                              radius: 20,
                              child: Icon(Icons.person, color: _kPrimary),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Text(
                      '${_getGreeting()} 👋',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Find & book your doctor',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Container(
                      decoration: BoxDecoration(
                        color: cardColor,
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.12),
                            blurRadius: 16,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: TextField(
                        controller: _searchController,
                        style: TextStyle(color: textColor),
                        onChanged: (value) =>
                            setState(() => _searchQuery = value),
                        decoration: InputDecoration(
                          hintText: 'Search clinics, doctors, specialty...',
                          hintStyle: TextStyle(color: subTextColor),
                          prefixIcon:
                              const Icon(Icons.search, color: _kPrimary),
                          suffixIcon: _searchQuery.isEmpty
                              ? null
                              : IconButton(
                                  icon: const Icon(Icons.clear,
                                      color: Colors.grey),
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() => _searchQuery = '');
                                  },
                                ),
                          filled: true,
                          fillColor: cardColor,
                          contentPadding:
                              const EdgeInsets.symmetric(vertical: 14),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide.none,
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide.none,
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // ---- Specialty quick filters ----
            SliverToBoxAdapter(
              child: SizedBox(
                height: 110,
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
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
                          Container(
                            width: 52,
                            height: 52,
                            decoration: BoxDecoration(
                              color:
                                  isActive ? _kPrimary : Colors.transparent,
                              borderRadius: BorderRadius.circular(16),
                              border: isActive
                                  ? null
                                  : Border.all(
                                      color: isDark
                                          ? Colors.grey.shade700
                                          : Colors.grey.shade300,
                                    ),
                            ),
                            child: Icon(
                              item['icon'] as IconData,
                              color: isActive ? Colors.white : _kPrimary,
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
                              color: isActive ? _kPrimary : chipTextColor,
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
            StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance
                  .collection('clinic')
                  .where('active', isEqualTo: true)
                  .snapshots(),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const SliverFillRemaining(
                    child: Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.wifi_off, color: Colors.grey, size: 48),
                          SizedBox(height: 16),
                          Text(
                            'Unable to load clinics. Check your connection.',
                            style: TextStyle(color: Colors.grey, fontSize: 16),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  );
                }
                if (!snapshot.hasData) {
                  return const SliverFillRemaining(
                    child: Center(child: CircularProgressIndicator()),
                  );
                }

                final allClinics = snapshot.data!.docs;
                final query = _searchQuery.trim().toLowerCase();
                final activeKeywords = _kSpecialtyKeywords[_activeFilter];

                final filteredClinics = allClinics.where((clinic) {
                  final name =
                      (clinic['name'] ?? '').toString().toLowerCase();
                  final doctor =
                      (clinic['doctor'] ?? '').toString().toLowerCase();
                  final specialty =
                      (clinic['specialty'] ?? '').toString().toLowerCase();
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
                          ? 'No clinics for $_activeFilter'
                          : 'No clinics available');

                  return SliverFillRemaining(
                    child: Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(
                            Icons.search_off,
                            color: Colors.grey,
                            size: 64,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            emptyMessage,
                            style: const TextStyle(
                              color: Colors.grey,
                              fontSize: 16,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ],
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
                        // Firestore preserves whatever numeric type was
                        // written (int or double), so cast via `num` first
                        // rather than straight to `int` — a doc saved with
                        // e.g. openHour: 9.0 would otherwise throw here.
                        final openHour =
                            ((clinic['openHour'] ?? 9) as num).toInt();
                        final closeHour =
                            ((clinic['closeHour'] ?? 18) as num).toInt();
                        final clinicData =
                            (clinic.data() as Map<String, dynamic>?) ?? {};
                        final consultationFee =
                            (clinicData['consultationFee'] ?? 0) as num;
                        final bookingFee =
                            (clinicData['bookingFee'] ?? 0) as num;
                        return _ClinicCard(
                          name: clinic['name'] ?? '',
                          doctor: clinic['doctor'] ?? '',
                          specialty: clinic['specialty'] ?? '',
                          location: clinic['location'] ?? '',
                          timing: clinic['timing'] ?? '',
                          isOpen: _isOpenNow(openHour, closeHour),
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
    final chipBg = isDark ? Colors.grey.shade800 : Colors.grey.shade100;
    final dividerColor = isDark ? Colors.grey.shade800 : Colors.grey.shade100;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: cardColor,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isDark ? Colors.grey.shade800 : Colors.grey.shade200,
          ),
          boxShadow: [
            BoxShadow(
              color: shadowColor,
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: _kPrimary,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Center(
                    child: Text(
                      _initials(doctor.isNotEmpty ? doctor : name),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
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
                        style: const TextStyle(
                          fontSize: 13.5,
                          color: _kPrimary,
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
                                color: subTextColor,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: isOpen
                        ? Colors.green.withValues(alpha: 0.1)
                        : Colors.red.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: isOpen ? Colors.green : Colors.red,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        isOpen ? 'Open' : 'Closed',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: isOpen
                              ? Colors.green.shade700
                              : Colors.red.shade700,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Container(height: 1, color: dividerColor),
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(Icons.location_on_outlined, color: subTextColor, size: 16),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    location,
                    style: TextStyle(color: subTextColor, fontSize: 13),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 12),
                Icon(Icons.access_time, color: subTextColor, size: 16),
                const SizedBox(width: 4),
                Text(
                  timing,
                  style: TextStyle(color: subTextColor, fontSize: 13),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: onTap,
                style: OutlinedButton.styleFrom(
                  foregroundColor: _kPrimary,
                  side: const BorderSide(color: _kPrimary),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: const Text(
                  'Book Appointment',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}