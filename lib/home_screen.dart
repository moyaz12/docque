import 'speciality_rail.dart';
import 'clinic_hours.dart';
import 'notification_inbox.dart';
import 'package:flutter/material.dart';
import 'app_motion.dart';
import 'app_theme.dart';
import 'app_layout.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'clinic_screen.dart';
import 'consultation_screens.dart';
import 'patient_tools.dart';

// ---- Palette (sky blue + deep navy) ----
const _kPrimary = AppColors.brandInk;
// Sky-blue accent for text/icons on dark surfaces.
const _kPrimaryLight = AppColors.brand;
const _kAccent = AppColors.brand; // CTA
const _kTint = AppColors.tint;
const _kText = AppColors.ink;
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
  {'label': "Women's Health", 'icon': Icons.female},
  {'label': 'ENT', 'icon': Icons.hearing},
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
  'Ortho': ['orthoped', 'orthopaed', 'bone', 'joint'],
  "Women's Health": ['gynae', 'gyne', 'obstet', "women's health", 'women health'],
  'ENT': ['otolaryng', 'ear nose', 'ear, nose'],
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
}

const _reviewClinics = <_ClinicPreview>[
  _ClinicPreview('review-clinic', {
    'name': 'Sample Clinic', 'doctor': 'Dr. Alex Demo',
    'specialty': 'General Physician', 'location': 'Sample location',
    'timing': '9:00 AM – 6:00 PM', 'openHour': 0, 'closeHour': 24,
    'consultationFee': 500, 'bookingFee': 19, 'queueCount': 3, 'nowServing': 2,
  }),
];

// The landing page only presents actions. Directory data and the original
// clinic cards remain in the clinic-picker route below.
class HomeScreen extends StatefulWidget {
  final String phone;
  final bool reviewMode;
  final VoidCallback? onReviewChat;
  final ValueChanged<String>? onReviewBooked;
  const HomeScreen({
    super.key,
    required this.phone,
    this.reviewMode = false,
    this.onReviewChat,
    this.onReviewBooked,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String _location = '';

  Future<void> _chooseLocation() async {
    final locations = widget.reviewMode
        ? Future.value(_reviewClinics)
        : _activeClinics().get().then((snapshot) => snapshot.docs
            .map((doc) => _ClinicPreview(doc.id, doc.data())).toList());
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => _ClinicLocationSheet(
        clinics: locations,
        selected: _location,
      ),
    );
    if (!mounted || picked == null) return;
    setState(() => _location = picked);
  }

  void _openDirectory({String filter = 'All', bool autofocus = false}) {
    Navigator.push(context, MaterialPageRoute(
      builder: (_) => _ClinicDirectoryScreen(
        phone: widget.phone,
        reviewMode: widget.reviewMode,
        onReviewBooked: widget.onReviewBooked,
        initialLocation: _location,
        initialFilter: filter,
        autofocus: autofocus,
      ),
    ));
  }

  void _openChat() {
    if (widget.reviewMode) {
      widget.onReviewChat?.call();
      return;
    }
    Navigator.push(context, MaterialPageRoute(
      builder: (_) => const ConsultationHub(initialTabIndex: 1),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: AppPageBody(
          child: ListView(
            key: const PageStorageKey('patient-home-scroll'),
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
            children: [
              Row(children: [
                Expanded(child: Semantics(
                  button: true,
                  label: 'Choose clinic location',
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: _chooseLocation,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: Row(children: [
                          Icon(Icons.location_on_outlined, color: scheme.primary, size: 26),
                          const SizedBox(width: 8),
                          Flexible(child: Text(
                            _location.isEmpty ? 'All locations' : _location,
                            style: theme.textTheme.titleMedium?.copyWith(fontSize: 18),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          )),
                          const SizedBox(width: 4),
                          Icon(Icons.keyboard_arrow_down_rounded, color: scheme.onSurfaceVariant),
                        ]),
                      ),
                    ),
                  ),
                )),
                if (!widget.reviewMode) const SizedBox(width: 8),
                if (!widget.reviewMode) const NotificationInboxButton(),
              ]),
              const SizedBox(height: 10),
              Semantics(
                button: true,
                child: Card(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(color: scheme.outlineVariant),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => _openDirectory(autofocus: true),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                      child: Row(children: [
                        Icon(Icons.search_rounded, color: scheme.primary, size: 25),
                        const SizedBox(width: 12),
                        Expanded(child: Text('Search doctors or clinics',
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontSize: 16, color: scheme.onSurfaceVariant))),
                      ]),
                    ),
                  ),
                ),
              ),
              if (widget.reviewMode) Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text('Review mode · sample data · no payments',
                  style: theme.textTheme.bodySmall),
              ),
              const SizedBox(height: 18),
              _HomeActionCard(
                title: 'Chat with a Doctor',
                subtitle: 'Talk to a doctor online',
                icon: Icons.chat_bubble_outline_rounded,
                primary: true,
                onTap: _openChat,
              ),
              const SizedBox(height: 12),
              _HomeActionCard(
                title: 'Book Clinic Visit',
                subtitle: 'Choose a doctor and clinic',
                icon: Icons.calendar_month_outlined,
                onTap: _openDirectory,
              ),
              const SizedBox(height: 24),
              SpecialityRail(items:_specialities,onSelect:(filter)=>_openDirectory(filter:filter)),
              // Preserve live token tracking and payment help. It only renders
              // when the existing current-appointment service has data/error.
              if (!widget.reviewMode) const CurrentAppointmentCard(),
            ],
          ),
        ),
      ),
    );
  }
}

Query<Map<String, dynamic>> _activeClinics() =>
    FirebaseFirestore.instance.collection('clinic').where('active', isEqualTo: true);

class _ClinicLocationSheet extends StatelessWidget {
  final Future<List<_ClinicPreview>> clinics;
  final String selected;
  const _ClinicLocationSheet({required this.clinics, required this.selected});

  @override
  Widget build(BuildContext context) => SafeArea(
    child: FractionallySizedBox(
      heightFactor: .7,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text('Choose clinic location', style: Theme.of(context).textTheme.titleLarge),
        ),
        ListTile(
          leading: const Icon(Icons.public),
          title: const Text('All locations'),
          trailing: selected.isEmpty ? const Icon(Icons.check_circle_outline) : null,
          onTap: () => Navigator.pop(context, ''),
        ),
        const Divider(height: 1),
        Expanded(child: FutureBuilder<List<_ClinicPreview>>(
          future: clinics,
          builder: (context, snapshot) {
            if (snapshot.hasError) return const AppEmptyState(
              icon: Icons.cloud_off_outlined, title: 'Could not load locations',
              message: 'Choose all locations or try again later.');
            if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
            final locations = snapshot.data!.map((clinic) =>
                (clinic['location'] ?? '').toString().trim())
                .where((location) => location.isNotEmpty).toSet().toList()
              ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
            if (locations.isEmpty) return const AppEmptyState(
              icon: Icons.location_off_outlined, title: 'No clinic locations yet',
              message: 'You can still browse all clinics.');
            return ListView.builder(
              itemCount: locations.length,
              itemBuilder: (context, index) {
                final location = locations[index];
                return ListTile(
                  leading: const Icon(Icons.location_on_outlined),
                  title: Text(location),
                  trailing: selected == location ? const Icon(Icons.check_circle_outline) : null,
                  onTap: () => Navigator.pop(context, location),
                );
              },
            );
          },
        )),
      ]),
    ),
  );
}

class _HomeActionCard extends StatelessWidget {
  final String title, subtitle;
  final IconData icon;
  final bool primary;
  final VoidCallback onTap;
  const _HomeActionCard({required this.title, required this.subtitle,
    required this.icon, required this.onTap, this.primary = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ink = primary ? AppColors.ink : scheme.onSurface;
    return Card(
      color: primary ? AppColors.brand : scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: primary ? Colors.transparent : scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Ink(
          decoration:BoxDecoration(gradient:primary?LinearGradient(colors:[
            Color.lerp(AppColors.brand,Colors.white,.21)!,AppColors.brand
          ]):null),
          child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: primary ? 132 : 86),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: primary ? 22 : 14),
            child: Row(children: [
              Container(
                width: primary ? 58 : 46,
                height: primary ? 58 : 46,
                decoration: BoxDecoration(
                  color: primary ? Colors.white.withValues(alpha: .56)
                    : AppColors.brand.withValues(alpha: .18),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(icon, size: primary ? 32 : 26,
                  color: primary ? AppColors.ink : scheme.primary),
              ),
              const SizedBox(width: 13),
              Expanded(child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleLarge?.copyWith(
                    fontSize: primary ? 22 : 18, color: ink,
                    fontWeight: FontWeight.w700, height: 1.15)),
                  const SizedBox(height: 6),
                  Text(subtitle, style: theme.textTheme.bodyMedium?.copyWith(
                    fontSize: 14, height: 1.3,
                    color: primary ? AppColors.ink : scheme.onSurfaceVariant)),
                ],
              )),
              const SizedBox(width: 6),
              Icon(Icons.arrow_forward_rounded, size: 23, color: ink),
            ]),
          ),
        )),
      ),
    );
  }
}

// Most icons use Flutter's Material outlines. These three small line drawings
// provide the literal stethoscope, tooth and bone requested without a new package.
enum _SpecialtyDrawing { stethoscope, tooth, bone }

class _SpecialtyIcon extends StatelessWidget {
  final IconData? icon;
  final _SpecialtyDrawing? drawing;
  const _SpecialtyIcon({this.icon, this.drawing});

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return drawing == null
        ? Icon(icon, size: 30, color: color)
        : CustomPaint(size: const Size.square(30),
            painter: _SpecialtyPainter(drawing!, color));
  }
}

class _SpecialtyPainter extends CustomPainter {
  final _SpecialtyDrawing drawing;
  final Color color;
  const _SpecialtyPainter(this.drawing, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 32, size.height / 32);
    final paint = Paint()..color = color..style = PaintingStyle.stroke
      ..strokeWidth = 2..strokeCap = StrokeCap.round..strokeJoin = StrokeJoin.round;
    final path = Path();
    switch (drawing) {
      case _SpecialtyDrawing.stethoscope:
        path.moveTo(6, 5); path.lineTo(4, 5); path.lineTo(4, 11);
        path.cubicTo(4, 22, 20, 22, 20, 11); path.lineTo(20, 5); path.lineTo(18, 5);
        path.moveTo(12, 19); path.lineTo(12, 23);
        path.cubicTo(12, 31, 26, 31, 26, 22); path.lineTo(26, 18);
        canvas.drawCircle(const Offset(26, 14), 3.5, paint);
        break;
      case _SpecialtyDrawing.tooth:
        path.moveTo(16, 5); path.cubicTo(10, 1, 4, 4, 5, 12);
        path.cubicTo(6, 20, 9, 29, 12, 28);
        path.cubicTo(14, 28, 13, 18, 16, 18);
        path.cubicTo(19, 18, 18, 28, 20, 28);
        path.cubicTo(23, 29, 26, 20, 27, 12);
        path.cubicTo(28, 4, 22, 1, 16, 5); path.close();
        path.moveTo(16, 5); path.quadraticBezierTo(18, 7, 21, 7);
        break;
      case _SpecialtyDrawing.bone:
        path.moveTo(11, 10); path.lineTo(21, 20);
        path.cubicTo(27, 18, 31, 24, 26, 27);
        path.cubicTo(26, 32, 19, 30, 19, 25);
        path.lineTo(7, 13);
        path.cubicTo(1, 14, 0, 8, 5, 6);
        path.cubicTo(5, 0, 12, 2, 11, 10); path.close();
        break;
    }
    canvas.drawPath(path, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SpecialtyPainter oldDelegate) =>
      oldDelegate.drawing != drawing || oldDelegate.color != color;
}

const _specialities=<(String,String,Widget)>[
    ('General Doctor', 'General', _SpecialtyIcon(drawing: _SpecialtyDrawing.stethoscope)),
    ('Dentist', 'Dental', _SpecialtyIcon(drawing: _SpecialtyDrawing.tooth)),
    ('Skin', 'Skin', _SpecialtyIcon(icon: Icons.face_retouching_natural_outlined)),
    ('Child', 'Child', _SpecialtyIcon(icon: Icons.child_care_outlined)),
    ("Women's Health", "Women's Health", _SpecialtyIcon(icon: Icons.female)),
    ('Eye', 'Eye', _SpecialtyIcon(icon: Icons.remove_red_eye_outlined)),
    ('ENT', 'ENT', _SpecialtyIcon(icon: Icons.hearing)),
    ('Bones', 'Ortho', _SpecialtyIcon(drawing: _SpecialtyDrawing.bone)),
];

Widget reviewBookingDirectory(ValueChanged<String> onBooked) => _ClinicDirectoryScreen(
  phone:'0000000000', initialFilter:'All',initialLocation:'',reviewMode:true,
  autofocus:false,onReviewBooked:onBooked,
);

// Patients choose a listing explicitly. Chat doctor UIDs are not clinic IDs.
Widget chatBookingDirectory(String phone, String doctorName) => _ClinicDirectoryScreen(
  phone: phone, initialFilter: 'All', initialLocation: '', reviewMode: false,
  autofocus: false, initialSearch: doctorName,
);

class _ClinicDirectoryScreen extends StatefulWidget {
  final String phone, initialFilter, initialLocation, initialSearch;
  final bool reviewMode, autofocus;
  final ValueChanged<String>? onReviewBooked;
  const _ClinicDirectoryScreen({
    required this.phone, required this.initialFilter, required this.initialLocation,
    required this.reviewMode, required this.autofocus, this.onReviewBooked, this.initialSearch = '',
  });

  @override
  State<_ClinicDirectoryScreen> createState() => _ClinicDirectoryScreenState();
}

class _ClinicDirectoryScreenState extends State<_ClinicDirectoryScreen> {
  late final _search = TextEditingController(text: widget.initialSearch);
  late String _filter = widget.initialFilter;
  late String _location = widget.initialLocation;
  late String _query = widget.initialSearch;
  late final Stream<List<_ClinicPreview>> _clinics = widget.reviewMode
      ? Stream.value(_reviewClinics)
      : _activeClinics().snapshots().map((snapshot) => snapshot.docs
          .map((doc) => _ClinicPreview(doc.id, doc.data())).toList());

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _matchesSpecialty(String specialty) {
    if (_filter == 'All') return true;
    return (_filter == 'ENT' && RegExp(r'\bent\b', caseSensitive: false).hasMatch(specialty))
      || (_kSpecialtyKeywords[_filter]?.any(specialty.contains) ?? false);
  }

  void _clear() {
    _search.clear();
    setState(() { _query = ''; _filter = 'All'; _location = ''; });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(title: const Text('Find a clinic')),
      body: SafeArea(child: AppPageBody(child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: TextField(
            controller: _search,
            autofocus: widget.autofocus,
            textInputAction: TextInputAction.search,
            onChanged: (value) => setState(() => _query = value),
            onSubmitted: (_) => FocusManager.instance.primaryFocus?.unfocus(),
            decoration: InputDecoration(
              labelText: 'Search doctors or clinics',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _query.isEmpty ? null : IconButton(
                tooltip: 'Clear search',
                icon: const Icon(Icons.close),
                onPressed: () { _search.clear(); setState(() => _query = ''); },
              ),
            ),
          ),
        ),
        if (_location.isNotEmpty) Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Align(alignment: Alignment.centerLeft, child: InputChip(
            avatar: const Icon(Icons.location_on_outlined),
            label: Text(_location, maxLines: 2, overflow: TextOverflow.ellipsis),
            onDeleted: () => setState(() => _location = ''),
          )),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
          child: InputDecorator(
            decoration: const InputDecoration(
              labelText: 'Speciality',
              contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: _filter,
                isExpanded: true,
                items: [
                  for (final item in _kSpecialtyFilters)
                    DropdownMenuItem(
                      value: item['label'] as String,
                      child: Text(switch (item['label']) {
                        'All' => 'All specialities',
                        'General' => 'General Doctor',
                        'Dental' => 'Dentist',
                        'Ortho' => 'Bones',
                        _ => item['label'] as String,
                      }),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _filter = value);
                },
              ),
            ),
          ),
        ),
        Expanded(child: StreamBuilder<List<_ClinicPreview>>(
          stream: _clinics,
          builder: (context, snapshot) {
            if (snapshot.hasError) return const AppEmptyState(
              icon: Icons.wifi_off, title: 'Unable to load clinics',
              message: 'Check your connection and try again.');
            if (!snapshot.hasData) return ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              children: List.generate(3, (_) => _SkeletonCard(
                cardColor: scheme.surface, isDark: isDark,
                shadowColor: Colors.transparent)),
            );
            final query = _query.trim().toLowerCase();
            final filtered = snapshot.data!.where((clinic) {
              final name = (clinic['name'] ?? '').toString().toLowerCase();
              final doctor = (clinic['doctor'] ?? '').toString().toLowerCase();
              final specialty = "${clinic['specialty'] ?? ''} ${clinic['systemOfMedicine'] ?? ''}".toLowerCase();
              final location = (clinic['location'] ?? '').toString().trim().toLowerCase();
              return (_location.isEmpty || location == _location.toLowerCase()) &&
                _matchesSpecialty(specialty) &&
                (query.isEmpty || name.contains(query) || doctor.contains(query)
                  || specialty.contains(query) || location.contains(query));
            }).toList();
            if (filtered.isEmpty) return Center(child: SingleChildScrollView(
              padding: const EdgeInsets.all(28),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.search_off, size: 42, color: scheme.onSurfaceVariant),
                const SizedBox(height: 12),
                Text('No matching clinics', style: theme.textTheme.titleMedium),
                if (query.isNotEmpty || _filter != 'All' || _location.isNotEmpty)
                  TextButton(onPressed: _clear, child: const Text('Clear filters')),
              ]),
            ));
            return ListView.builder(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              itemCount: filtered.length,
              itemBuilder: (context, index) {
                final clinic = filtered[index];
                final openHour = ((clinic['openHour'] ?? 9) as num).toInt();
                final closeHour = ((clinic['closeHour'] ?? 18) as num).toInt();
                return _ClinicCard(
                  name: clinic['name'] ?? '',
                  doctor: clinic['doctor'] ?? '',
                  specialty: clinic['specialty'] ?? '',
                  location: clinic['location'] ?? '',
                  timing: clinic['timing'] ?? '',
                  isOpen: clinicIsOpen(clinicNow().hour, openHour, closeHour),
                  openHour: openHour,
                  queueCount: (clinic['queueCount'] as num?)?.toInt(),
                  nowServing: (clinic['nowServing'] as num?)?.toInt(),
                  cardColor: scheme.surface,
                  textColor: scheme.onSurface,
                  subTextColor: scheme.onSurfaceVariant,
                  shadowColor: Colors.transparent,
                  onTap: () => Navigator.push(context, MaterialPageRoute(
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
                      consultationFee: ((clinic['consultationFee'] ?? 0) as num).toInt(),
                      bookingFee: ((clinic['bookingFee'] ?? 19) as num).toInt(),
                    ),
                  )),
                );
              },
            );
          },
        )),
      ]))),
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