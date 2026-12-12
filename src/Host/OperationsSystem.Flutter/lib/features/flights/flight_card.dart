import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../work/work_projection.dart'
    show savedWorkNeedsReview, savedWorkSyncFailed;
import '../work/work_rules.dart' show flightLocked, validWorkVersion;
import 'flight_labels.dart';
import 'flight_visibility.dart';
import 'flights_repository.dart';

String? flightText(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;

String flightTitle(FlightData flight) {
  final number = flightText(flight['flightNumber']);
  final iata = flightText(flight['customerIataCode']);
  if (number == null) {
    return flight['isFlight'] == false ? 'Non-flight work order' : 'Flight';
  }
  if (iata == null || number.toUpperCase().startsWith(iata.toUpperCase())) {
    return number;
  }
  return '$iata-$number';
}

String? flightDateLabel(BuildContext context, Object? value, Object? zone) {
  final date = flightLocalTime(value, zone);
  return date == null
      ? null
      : MaterialLocalizations.of(context).formatMediumDate(date);
}

String? flightTimeLabel(BuildContext context, Object? value, Object? zone) {
  final date = flightLocalTime(value, zone);
  if (date == null) return null;
  return MaterialLocalizations.of(context).formatTimeOfDay(
    TimeOfDay(hour: date.hour, minute: date.minute),
    alwaysUse24HourFormat: true,
  );
}

String? flightDateTimeLabel(BuildContext context, Object? value, Object? zone) {
  final date = flightDateLabel(context, value, zone);
  final time = flightTimeLabel(context, value, zone);
  return date == null || time == null ? null : '$date · $time';
}

class AdHocCreationAttribution extends StatelessWidget {
  const AdHocCreationAttribution({
    super.key,
    required this.flight,
    this.padding = EdgeInsets.zero,
  });

  final FlightData flight;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final creator = flightText(flight['createdByDisplayName']);
    if (creator == null ||
        flight['isAdHocFlight'] != true ||
        flight['localOnly'] == true ||
        !validWorkVersion(flight['rowVersion'])) {
      return const SizedBox.shrink();
    }
    final timestamp = flightDateTimeLabel(
      context,
      flight['createdAtUtc'],
      flight['stationTimeZoneId'],
    );
    final message =
        flightLabel(
              context,
              timestamp == null
                  ? 'Created by {name}.'
                  : 'Created by {name} on {timestamp}.',
            )
            .replaceFirst('{timestamp}', timestamp ?? '')
            .replaceFirst('{name}', creator);
    final theme = Theme.of(context);
    return Padding(
      padding: padding,
      child: Text(
        message,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class FlightApprovalNote extends StatelessWidget {
  const FlightApprovalNote({
    super.key,
    required this.flight,
    this.padding = const EdgeInsetsDirectional.fromSTEB(12, 0, 12, 12),
  });

  final FlightData flight;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    if (!flightLocked(flight)) return const SizedBox.shrink();
    final reviewer = flightText(flight['approvedByDisplayName']);
    final timestamp = flightDateTimeLabel(
      context,
      flight['approvedAtUtc'],
      flight['stationTimeZoneId'],
    );
    if (reviewer == null || timestamp == null) return const SizedBox.shrink();
    final message = flightLabel(
      context,
      'This flight was approved by {name} on {timestamp}.',
    ).replaceFirst('{timestamp}', timestamp).replaceFirst('{name}', reviewer);
    final theme = Theme.of(context);
    return Padding(
      padding: padding,
      child: Text(
        message,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class FlightCard extends StatefulWidget {
  const FlightCard({
    super.key,
    required this.flight,
    required this.repository,
    required this.now,
    this.onTap,
    this.compact = false,
    this.embedded = false,
    this.showSchedule = true,
    this.showActivity = false,
    this.pendingNotice,
  });

  final FlightData flight;
  final FlightsRepository repository;
  final DateTime now;
  final VoidCallback? onTap;
  final bool compact;
  final bool embedded;
  final bool showSchedule;
  final bool showActivity;
  final String? pendingNotice;

  @override
  State<FlightCard> createState() => _FlightCardState();
}

class _FlightCardState extends State<FlightCard> {
  late Future<Uint8List?> _logo;

  @override
  void initState() {
    super.initState();
    _requestLogo();
  }

  @override
  void didUpdateWidget(FlightCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository ||
        oldWidget.flight['customerId'] != widget.flight['customerId'] ||
        oldWidget.flight['customerLogoVersion'] !=
            widget.flight['customerLogoVersion']) {
      _requestLogo();
    }
  }

  void _requestLogo() => _logo = widget.repository.customerLogo(widget.flight);

  @override
  Widget build(BuildContext context) {
    final flight = widget.flight;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final status = flightStatus(flight, widget.now);
    final dark = theme.brightness == Brightness.dark;
    final statusColor = switch (status) {
      FlightStatus.dueSoon =>
        dark ? const Color(0xffffd084) : const Color(0xff715200),
      FlightStatus.awaitingArrival =>
        dark ? const Color(0xffffb475) : const Color(0xff804000),
      FlightStatus.onGround =>
        dark ? const Color(0xff9cc9ff) : const Color(0xff145286),
      FlightStatus.returnToRamp =>
        dark ? const Color(0xffd9b8ff) : const Color(0xff693b94),
      FlightStatus.conflict =>
        dark ? const Color(0xffffb4c6) : const Color(0xff8d1235),
      FlightStatus.canceled =>
        dark ? const Color(0xfffbb3ad) : const Color(0xff932921),
      FlightStatus.departed =>
        dark ? const Color(0xffbac8dd) : const Color(0xff465972),
      _ => colors.onSurfaceVariant,
    };

    final isFlight = flight['isFlight'] != false;
    final customer = flightText(flight['customerName']);
    final unnamedOrder =
        !isFlight && flightText(flight['flightNumber']) == null;
    final title = unnamedOrder && customer != null
        ? customer
        : flightLabel(context, flightTitle(flight));
    final aircraft =
        flightText(flight['arrivalAircraftTypeModel']) ??
        flightText(flight['aircraftTypeModel']);
    final category = !isFlight
        ? 'Non-flight work order'
        : flight['isAdHocFlight'] == true || flight['isMyAdHocFlight'] == true
        ? 'AdHoc'
        : flight['isPerLanding'] == true
        ? 'Per Landing'
        : 'Scheduled';
    final operation = flightText(flight['operationTypeName']);
    final rtr = flight['latestReturnToRampSequence'];
    final station =
        flightText(flight['stationIataCode']) ??
        flightText(flight['stationIata']);
    final numbers = MaterialLocalizations.of(context);
    final metadata = [
      ?station,
      flightLabel(context, category),
      if (aircraft != null)
        aircraft
      else if (isFlight)
        flightLabel(context, 'Aircraft N/A'),
      if (operation != null &&
          operation.toLowerCase() != category.toLowerCase())
        operation,
      if (rtr is int && rtr > 0)
        '${flightLabel(context, 'RTR')} ${numbers.formatDecimal(rtr)}',
    ].join(' · ');

    final zone = flight['stationTimeZoneId'];
    final sta = flightTimeLabel(context, flight['scheduledArrivalUtc'], zone);
    final std = flightTimeLabel(context, flight['scheduledDepartureUtc'], zone);
    final arrivalDate = flightDateLabel(
      context,
      flight['scheduledArrivalUtc'],
      zone,
    );
    final departureDate = flightDateLabel(
      context,
      flight['scheduledDepartureUtc'],
      zone,
    );
    final scheduledDay = DateTime.tryParse(
      flight['scheduledLocalDate']?.toString() ?? '',
    );
    final fallbackDate = scheduledDay == null
        ? null
        : MaterialLocalizations.of(context).formatMediumDate(scheduledDay);
    final spansDays =
        arrivalDate != null &&
        departureDate != null &&
        arrivalDate != departureDate;
    final date = spansDays
        ? null
        : arrivalDate ?? departureDate ?? fallbackDate;
    final summary = _summary(context, status);
    final activity = widget.showActivity
        ? flightDateTimeLabel(context, flight['lastInteractionAtUtc'], zone)
        : null;
    final titleStyle =
        (widget.compact
                ? theme.textTheme.titleMedium
                : theme.textTheme.titleLarge)
            ?.copyWith(
              color: colors.onSurface,
              fontWeight: FontWeight.w800,
              letterSpacing: -.35,
            );

    final identity = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _FlightLogo(image: _logo, compact: widget.compact, isFlight: isFlight),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(child: Text(title, style: titleStyle)),
                  if (flightLocked(flight)) ...[
                    const SizedBox(width: 6),
                    Icon(
                      Icons.lock_outline,
                      size: 15,
                      color: colors.onSurfaceVariant,
                      semanticLabel: flightLabel(
                        context,
                        'Flight approved and locked',
                      ),
                    ),
                  ],
                ],
              ),
              if (customer != null && !unnamedOrder)
                Text(
                  customer,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
    final badge = _StatusBadge(status: status, color: statusColor);

    final border = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(widget.embedded ? 10 : 14),
      side: widget.embedded
          ? BorderSide.none
          : BorderSide(color: colors.outlineVariant),
    );
    return Material(
      type: MaterialType.card,
      color: widget.embedded
          ? colors.surfaceContainerLow
          : colors.surfaceContainerLowest,
      shape: border,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onTap,
        child: Padding(
          padding: EdgeInsets.all(widget.compact ? 10 : 13),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final large = MediaQuery.textScalerOf(context).scale(14) > 18;
                  if (large || constraints.maxWidth < 270) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [identity, const SizedBox(height: 8), badge],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: identity),
                      const SizedBox(width: 9),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 128),
                        child: badge,
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 8),
              Text(
                metadata,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              if (widget.showSchedule && (sta != null || std != null)) ...[
                const SizedBox(height: 8),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: widget.embedded
                        ? colors.surfaceContainer
                        : colors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(9, 6, 9, 6),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final compactDate =
                            date != null &&
                            constraints.maxWidth >= 270 &&
                            MediaQuery.textScalerOf(context).scale(14) <= 17;
                        final dayLabel = date == null
                            ? null
                            : Text(
                                date,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                  fontWeight: FontWeight.w600,
                                ),
                              );
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (dayLabel != null && !compactDate) ...[
                              dayLabel,
                              const SizedBox(height: 5),
                            ],
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (compactDate) ...[
                                  Expanded(
                                    flex: 5,
                                    child: Padding(
                                      padding: const EdgeInsets.only(top: 3),
                                      child: dayLabel,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                ],
                                if (sta != null)
                                  Expanded(
                                    flex: 4,
                                    child: _ScheduleTime(
                                      label: 'STA',
                                      value: sta,
                                      day: spansDays ? arrivalDate : null,
                                    ),
                                  ),
                                if (sta != null && std != null)
                                  const SizedBox(width: 12),
                                if (std != null)
                                  Expanded(
                                    flex: 4,
                                    child: _ScheduleTime(
                                      label: 'STD',
                                      value: std,
                                      day: spansDays ? departureDate : null,
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ] else if (widget.showSchedule && date != null) ...[
                const SizedBox(height: 8),
                Text(date, style: theme.textTheme.bodySmall),
              ],
              if (activity != null) ...[
                const SizedBox(height: 8),
                _CardFact(
                  icon: Icons.history,
                  text: '${flightLabel(context, 'Last activity')} · $activity',
                  color: colors.onSurfaceVariant,
                ),
              ],
              if (summary != null || widget.pendingNotice != null) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 6,
                  children: [
                    if (summary != null)
                      Text(
                        summary,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color:
                              status == FlightStatus.awaitingArrival ||
                                  status == FlightStatus.dueSoon
                              ? statusColor
                              : colors.onSurfaceVariant,
                        ),
                      ),
                    if (widget.pendingNotice case final notice?)
                      _CardFact(
                        icon: switch (notice) {
                          savedWorkNeedsReview => Icons.priority_high_rounded,
                          savedWorkSyncFailed => Icons.sync_problem_outlined,
                          _ => Icons.cloud_upload_outlined,
                        },
                        text: flightLabel(context, notice),
                        color: switch (notice) {
                          savedWorkNeedsReview ||
                          savedWorkSyncFailed => colors.error,
                          _ => colors.onSurfaceVariant,
                        },
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  String? _summary(BuildContext context, FlightStatus status) {
    final flight = widget.flight;
    final numbers = MaterialLocalizations.of(context);
    if (status == FlightStatus.dueSoon ||
        status == FlightStatus.awaitingArrival) {
      final at = flightInstant(flight['scheduledArrivalUtc']);
      if (at == null) return null;
      final remaining = at.difference(widget.now);
      final seconds = remaining.inSeconds;
      if (seconds > 0) {
        return flightLabel(context, 'STA in {minutes} min').replaceFirst(
          '{minutes}',
          numbers.formatDecimal((seconds + 59) ~/ 60),
        );
      }
      if (seconds > -60) return flightLabel(context, 'STA now');
      final elapsed = remaining.abs();
      if (elapsed.inDays > 0) return null;
      if (elapsed.inHours == 0) {
        return flightLabel(
          context,
          'STA {minutes} min ago',
        ).replaceFirst('{minutes}', numbers.formatDecimal(elapsed.inMinutes));
      }
      return flightLabel(context, 'STA {hours} hr {minutes} min ago')
          .replaceFirst('{hours}', numbers.formatDecimal(elapsed.inHours))
          .replaceFirst(
            '{minutes}',
            numbers.formatDecimal(elapsed.inMinutes % 60),
          );
    }
    if (status == FlightStatus.canceled) {
      final canceled = flightDateTimeLabel(
        context,
        flight['latestCancellationAtUtc'],
        flight['stationTimeZoneId'],
      );
      return canceled == null
          ? null
          : '${flightLabel(context, 'Canceled')} $canceled';
    }
    final active = flight['activeWorkCount'];
    final done = flight['completedWorkCount'];
    if (active is! int || done is! int) return null;
    if (active == 0 && done == 0) {
      return widget.pendingNotice == null
          ? flightLabel(context, 'No services or tasks recorded')
          : null;
    }
    return '${numbers.formatDecimal(active)} ${flightLabel(context, 'active')}'
        ' · ${numbers.formatDecimal(done)} ${flightLabel(context, 'done')}';
  }
}

class _CardFact extends StatelessWidget {
  const _CardFact({
    required this.icon,
    required this.text,
    required this.color,
  });

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ExcludeSemantics(child: Icon(icon, size: 15, color: color)),
      const SizedBox(width: 5),
      Flexible(
        child: Text(
          text,
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: color, fontWeight: FontWeight.w700),
        ),
      ),
    ],
  );
}

class _FlightLogo extends StatelessWidget {
  const _FlightLogo({
    required this.image,
    required this.isFlight,
    required this.compact,
  });

  final Future<Uint8List?> image;
  final bool isFlight;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: compact ? 33 : 39,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceContainer,
            borderRadius: BorderRadius.circular(10),
          ),
          child: FutureBuilder<Uint8List?>(
            future: image,
            builder: (context, snapshot) {
              final icon = Icon(
                isFlight ? Icons.flight_outlined : Icons.assignment_outlined,
                color: colors.onSurfaceVariant,
                size: 20,
              );
              final data = snapshot.connectionState == ConnectionState.done
                  ? snapshot.data
                  : null;
              return data == null
                  ? icon
                  : Padding(
                      padding: const EdgeInsets.all(4),
                      child: Image.memory(
                        data,
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => icon,
                      ),
                    );
            },
          ),
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status, required this.color});

  final FlightStatus status;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final attention = status == FlightStatus.conflict;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(
          alpha: theme.brightness == Brightness.dark ? .19 : .09,
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(7, 4, 8, 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (attention)
              ExcludeSemantics(
                child: Icon(
                  Icons.warning_amber_rounded,
                  size: 14,
                  color: color,
                ),
              )
            else
              DecoratedBox(
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                child: const SizedBox.square(dimension: 6),
              ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                flightLabel(context, status.label),
                style: theme.textTheme.labelMedium?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ScheduleTime extends StatelessWidget {
  const _ScheduleTime({required this.label, required this.value, this.day});

  final String label;
  final String value;
  final String? day;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subtle = theme.colorScheme.onSurfaceVariant;
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            label: flightLabel(
              context,
              label == 'STA' ? 'Scheduled arrival' : 'Scheduled departure',
            ),
            excludeSemantics: true,
            child: Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: subtle,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Text(
            value,
            style: theme.textTheme.titleMedium?.copyWith(
              color: theme.colorScheme.onSurface,
              fontFeatures: const [FontFeature.tabularFigures()],
              fontWeight: FontWeight.w700,
            ),
          ),
          if (day != null)
            Text(
              day!,
              style: theme.textTheme.bodySmall?.copyWith(color: subtle),
            ),
        ],
      ),
    );
  }
}
