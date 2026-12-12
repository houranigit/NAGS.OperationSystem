import 'package:timezone/timezone.dart' as tz;

typedef FlightData = Map<String, dynamic>;

DateTime? flightInstant(Object? value) =>
    value is String &&
        RegExp(r'(Z|[+-]\d\d:\d\d)$', caseSensitive: false).hasMatch(value)
    ? DateTime.tryParse(value)?.toUtc()
    : null;

tz.Location? flightZone(Object? name) {
  if (name is! String || name.isEmpty) return null;
  try {
    return tz.getLocation(name);
  } on tz.LocationNotFoundException {
    return null;
  }
}

tz.TZDateTime? flightLocalTime(Object? value, Object? zoneName) {
  final instant = flightInstant(value);
  final zone = flightZone(zoneName);
  if (instant == null || zone == null) return null;
  return tz.TZDateTime.from(instant, zone);
}

List<FlightData> flightRecords(Object? source) =>
    source is List ? source.whereType<FlightData>().toList() : const [];

const _halfWindow = Duration(hours: 12);

bool isFlightVisible(FlightData flight, DateTime now, {bool detail = false}) {
  if (flightZone(flight['stationTimeZoneId']) == null) return false;
  if (detail && flight['isAutoClosed'] == true) return false;
  if (flight['isFlight'] == false) return true;

  final arrival = flightInstant(flight['scheduledArrivalUtc']);
  final departure = flightInstant(flight['scheduledDepartureUtc']);
  if (arrival == null || departure == null || departure.isBefore(arrival)) {
    return false;
  }
  final cutoff = now.subtract(_halfWindow);
  final future = now.add(_halfWindow);
  if (!detail && flight['visibilityPolicyVersion'] != 1) {
    return !arrival.isAfter(future) && !departure.isBefore(cutoff);
  }

  final arrivals = flightRecords(flight['arrivalSubmissions']);
  final departures = flightRecords(flight['departureSubmissions']);
  final cancellations = flightRecords(flight['cancellationSubmissions']);
  final returns = flightRecords(flight['returnToRamps']);
  if (detail &&
      flight['hasCancellationSubmission'] == true &&
      cancellations.isEmpty) {
    return !arrival.isAfter(future) && !departure.isBefore(cutoff);
  }

  final hasArrival = detail
      ? arrivals.isNotEmpty
      : flight['hasArrivalSubmission'];
  final hasDeparture = detail
      ? departures.isNotEmpty
      : flight['hasDepartureSubmission'];
  final canceled = detail
      ? cancellations.isNotEmpty
      : flight['hasCancellationSubmission'];
  final openReturn = detail
      ? returns.any((record) => record['departedAtUtc'] == null)
      : flight['hasOpenReturnToRamp'];
  if (hasArrival is! bool ||
      hasDeparture is! bool ||
      canceled is! bool ||
      openReturn is! bool) {
    return false;
  }
  if (!detail &&
      (hasDeparture && flight['latestDepartureAtUtc'] == null ||
          canceled && flight['latestCancellationAtUtc'] == null)) {
    return false;
  }
  if (openReturn || hasArrival && !hasDeparture) return true;

  final terminalTimes = detail
      ? <Object?>[
          ...departures.map((record) => record['atd']),
          ...returns.map((record) => record['departedAtUtc']),
          ...cancellations.map((record) => record['canceledAtUtc']),
        ]
      : <Object?>[
          flight['latestDepartureAtUtc'],
          flight['latestReturnToRampDepartureAtUtc'],
          flight['latestCancellationAtUtc'],
        ];
  final nonEmptyTimes = terminalTimes.nonNulls.toList();
  if (!hasArrival && !hasDeparture && !canceled && nonEmptyTimes.isEmpty) {
    return !arrival.isAfter(future);
  }
  final parsed = nonEmptyTimes.map(flightInstant).toList();
  return parsed.every((time) => time != null) &&
      parsed.any((time) => !time!.isBefore(cutoff));
}

enum FlightStatus {
  scheduled('Scheduled'),
  nonFlight('Non-flight'),
  dueSoon('Due soon'),
  awaitingArrival('Awaiting ATA'),
  onGround('On ground'),
  returnToRamp('RTR'),
  departed('Departed'),
  canceled('Canceled'),
  conflict('Conflict');

  const FlightStatus(this.label);
  final String label;
}

FlightStatus flightStatus(FlightData flight, DateTime now) {
  final arrival = flight['hasArrivalSubmission'] == true;
  final departure = flight['hasDepartureSubmission'] == true;
  final cancellation = flight['hasCancellationSubmission'] == true;
  final openReturn = flight['hasOpenReturnToRamp'] == true;

  if (cancellation) {
    return arrival ||
            departure ||
            openReturn ||
            flight['latestReturnToRampSequence'] != null
        ? FlightStatus.conflict
        : FlightStatus.canceled;
  }
  if (openReturn) return FlightStatus.returnToRamp;
  if (departure) return FlightStatus.departed;
  if (arrival) return FlightStatus.onGround;
  if (flight['isFlight'] == false) return FlightStatus.nonFlight;

  if (flight['hasArrivalSubmission'] == null ||
      flight['hasDepartureSubmission'] == null ||
      flight['hasCancellationSubmission'] == null) {
    return FlightStatus.scheduled;
  }
  final sta = flightInstant(flight['scheduledArrivalUtc']);
  if (sta == null) return FlightStatus.scheduled;
  if (!sta.isAfter(now)) return FlightStatus.awaitingArrival;
  return sta.difference(now) <= const Duration(minutes: 30)
      ? FlightStatus.dueSoon
      : FlightStatus.scheduled;
}
