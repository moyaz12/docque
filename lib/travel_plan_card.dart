import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_layout.dart';

class TravelPlanCard extends StatefulWidget {
  final String clinicId;
  final String bookingId;
  final int waitMinutes;
  final bool alertsEnabled;

  const TravelPlanCard({
    super.key,
    required this.clinicId,
    required this.bookingId,
    required this.waitMinutes,
    required this.alertsEnabled,
  });

  @override
  State<TravelPlanCard> createState() => _TravelPlanCardState();
}

class _TravelPlanCardState extends State<TravelPlanCard> {
  static const _bufferMinutes = 10;
  final _minutes = TextEditingController();
  bool _busy = false;
  String? _message;
  bool _roughEstimate = false;
  DateTime? _scheduled;
  late final _clinic = FirebaseFirestore.instance.collection('clinic').doc(widget.clinicId);

  Future<void> _estimate() async {
    setState(() { _busy = true; _message = null; });
    try {
      final clinic = (await _clinic.get().timeout(const Duration(seconds: 10))).data();
      final lat = clinic?['latitude'], lng = clinic?['longitude'];
      if (lat is! num || lng is! num || !lat.isFinite || !lng.isFinite ||
          lat.abs() > 90 || lng.abs() > 180) {
        if (mounted) setState(() => _message = 'This clinic has no map pin yet. Enter your travel time from Maps.');
        return;
      }
      if (!await Geolocator.isLocationServiceEnabled()) {
        if (mounted) setState(() => _message = 'Turn on location or enter your travel time manually.');
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
      if (permission != LocationPermission.whileInUse && permission != LocationPermission.always) {
        if (mounted) setState(() => _message = 'Location access is off. You can enter your travel time manually.');
        return;
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.medium, timeLimit: Duration(seconds: 12)),
      );
      final km = Geolocator.distanceBetween(position.latitude, position.longitude, lat.toDouble(), lng.toDouble()) / 1000;
      // A rough distance-based driving estimate. Maps provides the route and traffic.
      final minutes = (km * 1.3 / 25 * 60).ceil().clamp(1, 100000);
      if (minutes > 170) {
        if (mounted) setState(() {
          _minutes.clear();
          _roughEstimate = false;
          _scheduled = null;
          _message = 'This trip may take more than 170 minutes. Check Maps and plan directly with the clinic. Leave alerts support trips up to 170 minutes.';
        });
        return;
      }
      if (mounted) setState(() {
        _minutes.text = '$minutes';
        _roughEstimate = true;
        _scheduled = null;
      });
    } catch (_) {
      if (mounted) setState(() => _message = 'Could not estimate the trip. Check Maps and enter the travel minutes.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _directions() async {
    setState(() { _busy = true; _message = null; });
    try {
      final clinic = (await _clinic.get().timeout(const Duration(seconds: 10))).data();
      final lat = clinic?['latitude'], lng = clinic?['longitude'];
      final destination = lat is num && lng is num && lat.isFinite && lng.isFinite && lat.abs() <= 90 && lng.abs() <= 180
          ? '$lat,$lng'
          : [clinic?['name'], clinic?['address'], clinic?['location']].whereType<String>().where((value) => value.trim().isNotEmpty).join(', ');
      if (destination.isEmpty) throw StateError('Clinic address unavailable');
      final uri = Uri.https('www.google.com', '/maps/dir/', {'api': '1', 'destination': destination});
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) throw StateError('Maps unavailable');
    } catch (_) {
      if (mounted) setState(() => _message = 'Could not open directions. Check the clinic address.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _configure(int? travelMinutes) async {
    setState(() { _busy = true; _message = null; });
    try {
      String? deviceToken;
      if (travelMinutes != null) {
        final messaging = FirebaseMessaging.instance;
        final permission = await messaging.requestPermission();
        if (permission.authorizationStatus != AuthorizationStatus.authorized &&
            permission.authorizationStatus != AuthorizationStatus.provisional) {
          if (mounted) setState(() => _message = 'Allow DocQue notifications in your phone settings to receive a leave alert.');
          return;
        }
        deviceToken = await messaging.getToken().timeout(const Duration(seconds: 10));
        if (deviceToken == null) {
          if (mounted) setState(() => _message = 'Notification registration is unavailable. Try again in a moment.');
          return;
        }
      }
      final result = await FirebaseFunctions.instanceFor(region: 'asia-south1').httpsCallable('configureTravelReminder')
          .call({'clinicId': widget.clinicId, 'bookingId': widget.bookingId,
            'leadMinutes': travelMinutes == null ? null : travelMinutes + _bufferMinutes,
            if (deviceToken != null) 'deviceToken': deviceToken})
          .timeout(const Duration(seconds: 25));
      final data = result.data as Map;
      if (mounted) setState(() {
        _scheduled = data['leaveAt'] is num ? DateTime.fromMillisecondsSinceEpoch((data['leaveAt'] as num).toInt()) : null;
        _message = travelMinutes == null ? 'Leave alert turned off.'
            : data['sent'] == true ? 'This appointment already received its leave alert.'
            : _scheduled != null ? 'Leave alert scheduled. It adjusts as the queue moves.'
            : 'No leave time is scheduled. Check your queue status.';
      });
    } on FirebaseFunctionsException catch (error) {
      if (mounted) setState(() => _message = error.message ?? 'Could not save the alert. Retry shortly.');
    } catch (_) {
      if (mounted) setState(() => _message = 'Could not confirm the alert. Retry shortly.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() { _minutes.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final trip = int.tryParse(_minutes.text);
    final valid = trip != null && trip >= 1 && trip <= 170;
    final lead = valid ? (trip ?? 0) + _bufferMinutes : 0;
    final leaveIn = widget.waitMinutes - lead;
    final leaveTime = DateTime.now().add(Duration(minutes: leaveIn > 0 ? leaveIn : 0));
    final formatted = TimeOfDay.fromDateTime(leaveTime).format(context);
    return AppSectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Plan your trip', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 6),
      const Text('Use your current location once, or enter the travel minutes from Maps. We automatically add 10 minutes for check-in.'),
      Wrap(spacing: 8, children: [
        TextButton.icon(onPressed: _busy ? null : _estimate, icon: const Icon(Icons.my_location), label: const Text('Use my location')),
        TextButton.icon(onPressed: _busy ? null : _directions, icon: const Icon(Icons.directions_outlined), label: const Text('Directions')),
      ]),
      TextField(controller: _minutes, enabled: !_busy, keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
        decoration: const InputDecoration(labelText: 'Travel time in minutes', hintText: '1–170'),
        onChanged: (_) => setState(() { _roughEstimate = false; _scheduled = null; })),
      if (_roughEstimate) const Padding(padding: EdgeInsets.only(top: 8), child: Text('Rough driving estimate based on distance. Check Maps for the route and traffic.')),
      if (valid) Padding(padding: const EdgeInsets.only(top: 12), child: Text(
        leaveIn <= 0 ? 'Check directions now · your turn may be close' : 'Estimated time to leave · $formatted',
        style: const TextStyle(fontWeight: FontWeight.w700))),
      if (_busy) const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: LinearProgressIndicator()),
      if (_message != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_message!)),
      if (_scheduled != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(
        'Estimate when alert was set · ${TimeOfDay.fromDateTime(_scheduled!).format(context)}')),
      const SizedBox(height: 8),
      Wrap(spacing: 8, children: [
        FilledButton.icon(onPressed: !_busy && valid ? () => _configure(trip) : null,
          icon: const Icon(Icons.notifications_outlined), label: Text(widget.alertsEnabled ? 'Update leave alert' : 'Notify me when to leave')),
        if (widget.alertsEnabled) TextButton(onPressed: _busy ? null : () => _configure(null), child: const Text('Turn off alert')),
      ]),
      const SizedBox(height: 6),
      Text('Queue times can change. Your phone calculates the trip. The reminder uses travel minutes, without sharing your location.',
        style: Theme.of(context).textTheme.bodySmall),
    ]));
  }
}
