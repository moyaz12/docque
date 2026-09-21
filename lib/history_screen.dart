import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

const _kPrimary = Color(0xFF008B8B);

class HistoryScreen extends StatefulWidget {
  final String phone;

  /// When true, renders as the Appointments tab inside
  /// MainNavigationScreen: no back arrow, teal rounded-bottom header
  /// (matching Home/Profile), title "Appointments", and bookings split
  /// into an "Upcoming" section (status == waiting) above "History".
  /// When false (default), behaves exactly as before — a standalone
  /// pushed "Appointment History" screen.
  final bool embedded;

  const HistoryScreen({super.key, required this.phone, this.embedded = false});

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

  Future<void> _loadHistory() async {
    if (mounted) {
      setState(() {
        _isLoading = true;
        _loadFailed = false;
      });
    }

    try {
      final clinicsSnapshot =
          await FirebaseFirestore.instance.collection('clinic').get();

      final allBookings = <Map<String, dynamic>>[];

      for (final clinic in clinicsSnapshot.docs) {
        final bookingsSnapshot = await FirebaseFirestore.instance
            .collection('clinic')
            .doc(clinic.id)
            .collection('bookings')
            .where('phone', isEqualTo: widget.phone)
            .get();

        for (final booking in bookingsSnapshot.docs) {
          allBookings.add({
            ...booking.data(),
            'clinicName': clinic['name'] ?? 'Unknown Clinic',
            'doctorName': clinic['doctor'] ?? '',
            'specialty': clinic['specialty'] ?? '',
            'clinicId': clinic.id,
            'bookingId': booking.id,
          });
        }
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

  Color _statusColor(String status) {
    switch (status) {
      case 'done':
        return Colors.green;
      case 'cancelled':
        return Colors.red;
      case 'noshow':
        return Colors.orange;
      case 'waiting':
        return _kPrimary;
      default:
        return Colors.grey;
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
                    return const Padding(
                      padding: EdgeInsets.all(48),
                      child: CircularProgressIndicator(),
                    );
                  },
                  errorBuilder: (context, error, stackTrace) => const Padding(
                    padding: EdgeInsets.all(48),
                    child: Text('Could not load prescription image.'),
                  ),
                ),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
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

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(18),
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
                    color: statusColor.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(14),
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
                        style: const TextStyle(
                          color: _kPrimary,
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
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    _statusText(status),
                    style: TextStyle(
                      color: statusColor,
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
                  color: _kPrimary.withValues(alpha: 0.08),
                  borderRadius: const BorderRadius.only(
                    bottomLeft: Radius.circular(18),
                    bottomRight: Radius.circular(18),
                  ),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.description, color: _kPrimary, size: 16),
                    SizedBox(width: 8),
                    Text(
                      'View Prescription',
                      style: TextStyle(
                        color: _kPrimary,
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
      return const Center(child: CircularProgressIndicator(color: _kPrimary));
    }

    if (_loadFailed && _bookings.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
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
              ElevatedButton(
                onPressed: _loadHistory,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _kPrimary,
                  foregroundColor: Colors.white,
                ),
                child: const Text('Retry'),
              ),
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
      color: _kPrimary,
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
                  Colors.green,
                  cardColor,
                  shadowColor,
                  subTextColor,
                ),
                const SizedBox(width: 12),
                _summaryCard(
                  '$cancelled',
                  'Cancelled',
                  Colors.red,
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
    final scaffoldBg =
        isDark ? theme.scaffoldBackgroundColor : const Color(0xFFF4F6FA);
    final cardColor = theme.cardColor;
    final textColor = theme.colorScheme.onSurface;
    final subTextColor = isDark ? Colors.grey.shade400 : Colors.grey.shade600;
    final placeholderColor =
        isDark ? Colors.grey.shade600 : Colors.grey.shade400;
    final chipBg = isDark ? Colors.grey.shade800 : Colors.grey.shade100;
    final chipTextColor = isDark ? Colors.grey.shade300 : Colors.grey.shade700;
    final stripBg =
        isDark ? theme.scaffoldBackgroundColor : Colors.grey.shade50;
    final shadowColor = isDark
        ? Colors.black.withValues(alpha: 0.4)
        : Colors.black.withValues(alpha: 0.05);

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
                  color: _kPrimary,
                  borderRadius: BorderRadius.only(
                    bottomLeft: Radius.circular(28),
                    bottomRight: Radius.circular(28),
                  ),
                ),
                child: const Text(
                  'Appointments',
                  style: TextStyle(
                    color: Colors.white,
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
                color: _kPrimary,
                borderRadius: BorderRadius.only(
                  bottomLeft: Radius.circular(28),
                  bottomRight: Radius.circular(28),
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
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.arrow_back,
                          color: Colors.white, size: 22),
                    ),
                  ),
                  const SizedBox(width: 14),
                  const Text(
                    'Appointment History',
                    style: TextStyle(
                      color: Colors.white,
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