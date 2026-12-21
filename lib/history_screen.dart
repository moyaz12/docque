import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'app_motion.dart';
import 'app_theme.dart';
import 'patient_tools.dart';
import 'token_screen.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

// ---- Palette (sky blue + deep navy) ----
const _kPrimary = AppColors.brandInk;
const _kAccent = AppColors.brand; // CTA
const _kBg = AppColors.canvas;
const _kSurface = Color(0xFFFFFFFF);
const _kTint = AppColors.tint;
const _kText = AppColors.ink;
const _kTextSecondary = AppColors.muted;
const _kSuccess = Color(0xFF22A06B);
const _kWarning = Color(0xFFF5A623);
const _kDanger = Color(0xFFE5484D);
// Darker shades for text on tinted chips (AA contrast).
const _kSuccessText = Color(0xFF14724A);
const _kWarningText = Color(0xFF8A5A00);
const _kDangerText = Color(0xFFB3282D);
const _kStrip = Color(0xFFEDF7FB);

const _kHeaderGradient = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [AppColors.brand, AppColors.brand],
);

class HistoryScreen extends StatefulWidget {
  final String phone;
  final List<Map<String, dynamic>>? reviewBookings;

  /// When true, renders as the Appointments tab inside
  /// MainNavigationScreen: no back arrow, sky-blue rounded-bottom header
  /// (matching Home/Profile), title "Appointments", and bookings split
  /// into an "Upcoming" section (status == waiting) above "History".
  /// When false (default), behaves exactly as before — a standalone
  /// pushed "Appointment History" screen.
  final bool embedded;

  const HistoryScreen({super.key, required this.phone, this.embedded = false, this.reviewBookings});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  bool _isLoading = true;
  bool _loadFailed = false;
  List<Map<String, dynamic>> _bookings = [];

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  Future<void>? _loadingTask;
  bool _wasActive = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = TickerMode.valuesOf(context).enabled;
    if (active && !_wasActive && !_isLoading) _loadHistory();
    _wasActive = active;
  }
  Future<void> _loadHistory() => _loadingTask ??= _fetchHistory().whenComplete(() => _loadingTask = null);
  @override
  void didUpdateWidget(covariant HistoryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.reviewBookings != null && oldWidget.reviewBookings != widget.reviewBookings) {
      _bookings = List.of(widget.reviewBookings!);
      _isLoading = false;
      _loadFailed = false;
    }
  }

  Future<void> _fetchHistory() async {
    if (widget.reviewBookings != null) {
      if (mounted) setState(() {
        _bookings = List.of(widget.reviewBookings!);
        _isLoading = false;
        _loadFailed = false;
      });
      return;
    }
    if (mounted) {
      setState(() {
        _isLoading = true;
        _loadFailed = false;
      });
    }

    try {
      final clinicsSnapshot =
          await FirebaseFirestore.instance.collection('clinic').get().timeout(const Duration(seconds: 15));

      final allBookings = <Map<String, dynamic>>[];

      // Bound concurrency to avoid one network round-trip per clinic in sequence.
      final clinics = clinicsSnapshot.docs;
      for (var start = 0; start < clinics.length; start += 4) {
        final batch = clinics.skip(start).take(4);
        final results = await Future.wait(batch.map((clinic) async {
          final bookings = await clinic.reference.collection('bookings').where('phone', isEqualTo: widget.phone)
            .get().timeout(const Duration(seconds: 15));
          final data = clinic.data();
          return bookings.docs.map((booking) => <String, dynamic>{
            ...booking.data(), 'clinicName': data['name'] ?? 'Unknown Clinic',
            'doctorName': data['doctor'] ?? '', 'specialty': data['specialty'] ?? '',
            'clinicId': clinic.id, 'bookingId': booking.id,
          }).toList();
        }));
        for (final rows in results) { allBookings.addAll(rows); }
      }

      allBookings.sort((a, b) {
        final aDate = a['date'] as String? ?? '';
        final bDate = b['date'] as String? ?? '';
        return bDate.compareTo(aDate);
      });

      if (!mounted) return;
      setState(() {
        _bookings = allBookings;
        _isLoading = false;
        _loadFailed = false;
      });
    } catch (e) {
      debugPrint('[HistoryScreen] load failed: $e');
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _loadFailed = true;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not load appointments. Pull to refresh or try again.',
          ),
        ),
      );
    }
  }

  /// Base status color — used for icons, dots and chip tints.
  Color _statusColor(String status) {
    switch (status) {
      case 'done':
        return _kSuccess;
      case 'cancelled':
        return _kDanger;
      case 'noshow':
        return _kWarning;
      case 'waiting':
        return Theme.of(context).colorScheme.primary;
      default:
        return _kTextSecondary;
    }
  }

  /// Darker shade of the status color for text on a tinted chip.
  Color _statusTextColor(String status) {
    switch (status) {
      case 'done':
        return _kSuccessText;
      case 'cancelled':
        return _kDangerText;
      case 'noshow':
        return _kWarningText;
      case 'waiting':
        return Theme.of(context).colorScheme.primary;
      default:
        return _kTextSecondary;
    }
  }

  IconData _statusIcon(String status) {
    switch (status) {
      case 'done':
        return Icons.check_circle;
      case 'cancelled':
        return Icons.cancel;
      case 'noshow':
        return Icons.person_off;
      case 'waiting':
        return Icons.hourglass_top;
      default:
        return Icons.help_outline;
    }
  }

  String _statusText(String status) {
    switch (status) {
      case 'done':
        return 'Completed';
      case 'cancelled':
        return 'Cancelled';
      case 'noshow':
        return 'No-show';
      case 'waiting':
        return 'Waiting';
      default:
        return status;
    }
  }

  String _formatDate(String date) {
    try {
      final parts = date.split('-');
      final months = [
        '',
        'Jan',
        'Feb',
        'Mar',
        'Apr',
        'May',
        'Jun',
        'Jul',
        'Aug',
        'Sep',
        'Oct',
        'Nov',
        'Dec'
      ];
      final day = int.parse(parts[2]);
      final month = months[int.parse(parts[1])];
      final year = parts[0];
      final now = DateTime.now();
      final today =
          '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      if (date == today) return 'Today';
      return '$day $month $year';
    } catch (_) {
      return date;
    }
  }

  void _viewPrescription(BuildContext context, String url) {
    showDialog(
      context: context,
      builder: (context) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: InteractiveViewer(
                child: Image.network(
                  url,
                  loadingBuilder: (context, child, progress) {
                    if (progress == null) return child;
                    return Padding(
                      padding: EdgeInsets.all(48),
                      child: CircularProgressIndicator(color: Theme.of(context).colorScheme.primary),
                    );
                  },
                  errorBuilder: (context, error, stackTrace) => const Padding(
                    padding: EdgeInsets.all(48),
                    child: Text('Could not load prescription image.'),
                  ),
                ),
              ),
            ),
            MotionPress(child: TextButton(
              onPressed: () => Navigator.pop(context),
              style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.primary),
              child: const Text('Close'),
            )),
          ],
        ),
      ),
    );
  }

  Widget _summaryCard(
    String value,
    String label,
    Color color,
    Color cardColor,
    Color shadowColor,
    Color labelColor,
  ) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16),
        decoration: BoxDecoration(
          color: cardColor,
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: shadowColor,
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          children: [
            Text(
              value,
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.bold,
                color: color,
              ),
            ),
            const SizedBox(height: 2),
            Text(label, style: TextStyle(color: labelColor, fontSize: 12.5)),
          ],
        ),
      ),
    );
  }

  Widget _sectionLabel(String text, Color textColor) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 4, 2, 10),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.bold,
          color: textColor,
        ),
      ),
    );
  }

  Widget _bookingCard(
    Map<String, dynamic> booking, {
    required Color cardColor,
    required Color textColor,
    required Color subTextColor,
    required Color shadowColor,
    required Color chipBg,
    required Color chipTextColor,
    required Color stripBg,
  }) {
    final status = booking['status'] as String? ?? '';
    final statusColor = _statusColor(status);
    final statusTextColor = _statusTextColor(status);
    final india = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    final today = '${india.year}-${india.month.toString().padLeft(2, '0')}-${india.day.toString().padLeft(2, '0')}';

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: shadowColor,
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(
                    _statusIcon(status),
                    color: statusColor,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        booking['clinicName'] as String,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15.5,
                          color: textColor,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        booking['doctorName'] as String? ?? '',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.primary,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if ((booking['specialty'] as String?)?.isNotEmpty == true)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: chipBg,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              booking['specialty'] as String,
                              style: TextStyle(
                                fontSize: 11,
                                color: chipTextColor,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                // Tinted chip with a darker text shade of the same hue.
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    _statusText(status),
                    style: TextStyle(
                      color: statusTextColor,
                      fontWeight: FontWeight.w600,
                      fontSize: 11.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: stripBg,
              borderRadius: booking['prescriptionUrl'] != null
                  ? BorderRadius.zero
                  : const BorderRadius.only(
                      bottomLeft: Radius.circular(18),
                      bottomRight: Radius.circular(18),
                    ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(Icons.calendar_today, color: subTextColor, size: 13),
                    const SizedBox(width: 4),
                    Text(
                      _formatDate(booking['date'] as String? ?? ''),
                      style: TextStyle(color: subTextColor, fontSize: 12.5),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Icon(Icons.confirmation_number,
                        color: subTextColor, size: 13),
                    const SizedBox(width: 4),
                    Text(
                      'Token #${booking['token']}',
                      style: TextStyle(color: subTextColor, fontSize: 12.5),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Icon(Icons.person, color: subTextColor, size: 13),
                    const SizedBox(width: 4),
                    Text(
                      booking['name'] as String? ?? '',
                      style: TextStyle(color: subTextColor, fontSize: 12.5),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (widget.reviewBookings == null && (status == 'waiting' || status == 'noshow') && booking['date'] == today && booking['token'] is int)
            ListTile(
              leading: const Icon(Icons.directions_outlined),
              title: Text(status == 'noshow' ? 'Request to rejoin the queue' : 'Track queue & check in'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => TokenScreen(
                  yourToken: booking['token'] as int, clinicId: booking['clinicId'] as String,
                  bookingId: booking['bookingId'] as String?)));
                if (mounted) _loadHistory();
              },
            ),
          if (widget.reviewBookings == null && booking['clinicId'] is String && booking['bookingId'] is String)
            ListTile(leading: const Icon(Icons.receipt_long_outlined),
              title: const Text('Payment details & help'), trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PaymentRecordScreen(
                kind: 'booking', clinicId: booking['clinicId'] as String, sourceId: booking['bookingId'] as String)))),
          if (booking['prescriptionUrl'] != null)
            GestureDetector(
              onTap: () => _viewPrescription(
                context,
                booking['prescriptionUrl'] as String,
              ),
              child: Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.only(
                    bottomLeft: Radius.circular(18),
                    bottomRight: Radius.circular(18),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(Icons.description, color: Theme.of(context).colorScheme.primary, size: 16),
                    SizedBox(width: 8),
                    Text(
                      'View Prescription',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.primary,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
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

  Widget _buildBody({
    required Color cardColor,
    required Color textColor,
    required Color subTextColor,
    required Color placeholderColor,
    required Color chipBg,
    required Color chipTextColor,
    required Color stripBg,
    required Color shadowColor,
  }) {
    if (_isLoading) {
      return Center(child: CircularProgressIndicator(color: Theme.of(context).colorScheme.primary));
    }

    if (_loadFailed && _bookings.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.wifi_off, color: placeholderColor, size: 56),
              const SizedBox(height: 16),
              Text(
                'Could not load appointments',
                style: TextStyle(
                  color: subTextColor,
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                'Check your connection and try again',
                style: TextStyle(color: subTextColor, fontSize: 14),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              // Sky-blue action with dark text.
              MotionPress(child: ElevatedButton(
                onPressed: _loadHistory,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _kAccent,
                  foregroundColor: _kText,
                  elevation: 0,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 28, vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                child: const Text(
                  'Retry',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              )),
            ],
          ),
        ),
      );
    }

    if (_bookings.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.calendar_month_outlined,
                color: placeholderColor, size: 64),
            const SizedBox(height: 16),
            Text(
              'No appointments yet',
              style: TextStyle(
                color: subTextColor,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Your appointments will appear here',
              style: TextStyle(color: subTextColor, fontSize: 14),
            ),
          ],
        ),
      );
    }

    final completed = _bookings.where((b) => b['status'] == 'done').length;
    final cancelled =
        _bookings.where((b) => b['status'] == 'cancelled').length;
    final upcoming =
        _bookings.where((b) => b['status'] == 'waiting').toList();
    final history =
        _bookings.where((b) => b['status'] != 'waiting').toList();

    return RefreshIndicator(
      onRefresh: _loadHistory,
      color: Theme.of(context).colorScheme.primary,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            Row(
              children: [
                _summaryCard(
                  '${_bookings.length}',
                  'Total',
                  _kPrimary,
                  cardColor,
                  shadowColor,
                  subTextColor,
                ),
                const SizedBox(width: 12),
                _summaryCard(
                  '$completed',
                  'Completed',
                  _kSuccessText,
                  cardColor,
                  shadowColor,
                  subTextColor,
                ),
                const SizedBox(width: 12),
                _summaryCard(
                  '$cancelled',
                  'Cancelled',
                  _kDangerText,
                  cardColor,
                  shadowColor,
                  subTextColor,
                ),
              ],
            ),
            const SizedBox(height: 24),
            if (upcoming.isNotEmpty) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: _sectionLabel('Upcoming', textColor),
              ),
              ListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: upcoming.length,
                itemBuilder: (context, index) => _bookingCard(
                  upcoming[index],
                  cardColor: cardColor,
                  textColor: textColor,
                  subTextColor: subTextColor,
                  shadowColor: shadowColor,
                  chipBg: chipBg,
                  chipTextColor: chipTextColor,
                  stripBg: stripBg,
                ),
              ),
              const SizedBox(height: 10),
            ],
            Align(
              alignment: Alignment.centerLeft,
              child: _sectionLabel('History', textColor),
            ),
            history.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      'No past appointments yet',
                      style: TextStyle(color: subTextColor, fontSize: 13.5),
                    ),
                  )
                : ListView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: history.length,
                    itemBuilder: (context, index) => _bookingCard(
                      history[index],
                      cardColor: cardColor,
                      textColor: textColor,
                      subTextColor: subTextColor,
                      shadowColor: shadowColor,
                      chipBg: chipBg,
                      chipTextColor: chipTextColor,
                      stripBg: stripBg,
                    ),
                  ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final scaffoldBg = isDark ? theme.scaffoldBackgroundColor : _kBg;
    final cardColor = isDark ? theme.cardColor : _kSurface;
    final textColor = isDark ? theme.colorScheme.onSurface : _kText;
    final subTextColor = isDark ? Colors.grey.shade400 : _kTextSecondary;
    final placeholderColor =
        isDark ? Colors.grey.shade600 : _kTextSecondary.withValues(alpha: 0.6);
    final chipBg = isDark ? Colors.grey.shade800 : _kTint;
    final chipTextColor = isDark ? Colors.grey.shade300 : _kPrimary;
    final stripBg = isDark ? theme.scaffoldBackgroundColor : _kStrip;
    final shadowColor = isDark
        ? Colors.black.withValues(alpha: 0.4)
        : _kPrimary.withValues(alpha: 0.04);

    final content = _buildBody(
      cardColor: cardColor,
      textColor: textColor,
      subTextColor: subTextColor,
      placeholderColor: placeholderColor,
      chipBg: chipBg,
      chipTextColor: chipTextColor,
      stripBg: stripBg,
      shadowColor: shadowColor,
    );

    if (widget.embedded) {
      return Container(
        color: scaffoldBg,
        child: SafeArea(
          child: Column(
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                decoration: const BoxDecoration(
                  gradient: _kHeaderGradient,
                  borderRadius: BorderRadius.only(
                    bottomLeft: Radius.circular(24),
                    bottomRight: Radius.circular(24),
                  ),
                ),
                child: const Text(
                  'Appointments',
                  style: TextStyle(
                    color: AppColors.ink,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Expanded(child: content),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: scaffoldBg,
      body: SafeArea(
        child: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              decoration: const BoxDecoration(
                gradient: _kHeaderGradient,
                borderRadius: BorderRadius.only(
                  bottomLeft: Radius.circular(24),
                  bottomRight: Radius.circular(24),
                ),
              ),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: () => Navigator.pop(context),
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: const Icon(Icons.arrow_back,
                          color: AppColors.ink, size: 22),
                    ),
                  ),
                  const SizedBox(width: 14),
                  const Text(
                    'Appointment History',
                    style: TextStyle(
                      color: AppColors.ink,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(child: content),
          ],
        ),
      ),
    );
  }
}