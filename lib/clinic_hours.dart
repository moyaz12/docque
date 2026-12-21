// Match the calendar used by the booking and queue services.
DateTime clinicNow() =>
    DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));

bool clinicIsOpen(int hour, int start, int end) =>
    start <= end ? hour >= start && hour < end : hour >= start || hour < end;
