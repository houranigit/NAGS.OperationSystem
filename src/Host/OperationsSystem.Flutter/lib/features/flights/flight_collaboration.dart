import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/session.dart';
import '../../ui/section_index.dart';
import '../work/work_rules.dart' show newWorkId, validWorkVersion;
import 'flight_card.dart';
import 'flight_labels.dart';
import 'flight_visibility.dart';
import 'flights_repository.dart';

Future<bool?> showFlightInvitation(
  BuildContext context,
  FlightsRepository repository,
  FlightData flight, {
  ValueListenable<bool?>? connection,
}) => _open(
  context,
  _FlightCollaboration(
    repository: repository,
    flight: flight,
    share: false,
    connection: connection,
  ),
);

Future<bool?> showFlightShare(
  BuildContext context,
  FlightsRepository repository,
  FlightData flight,
) => _open(
  context,
  _FlightCollaboration(repository: repository, flight: flight, share: true),
);

Future<bool?> _open(BuildContext context, Widget child) =>
    showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      requestFocus: false,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (_) => child,
    );

class _FlightCollaboration extends StatefulWidget {
  const _FlightCollaboration({
    required this.repository,
    required this.flight,
    required this.share,
    this.connection,
  });

  final FlightsRepository repository;
  final FlightData flight;
  final bool share;
  final ValueListenable<bool?>? connection;

  @override
  State<_FlightCollaboration> createState() => _FlightCollaborationState();
}

class _FlightCollaborationState extends State<_FlightCollaboration> {
  final _search = TextEditingController();
  final _message = TextEditingController();
  final _recipientScroll = ScrollController();
  final _recipientAnchors = <String, GlobalKey>{};
  final _selected = <String>{};
  List<FlightData> _staff = const [];
  List<FlightData> _unavailableInvites = const [];
  Map<String, List<FlightData>> _shareStaff = const {};
  Locale _shareLocale = const Locale('en');
  FlightData? _current;
  String? _error;
  String? _shareId;
  FlightData? _frozenShare;
  bool _loading = true;
  bool _sending = false;
  bool _compose = false;
  String _lastSearch = '';
  int _jumpRevision = 0;
  int _loadRevision = 0;

  String get _flightId => widget.flight['id'] as String;
  bool get _offline => widget.connection?.value == false;
  bool get _editable =>
      !_sending && !_loading && !_offline && _frozenShare == null;
  bool get _canSendInvitation =>
      _editable &&
      _selected.isNotEmpty &&
      _unavailableInvites.isEmpty &&
      validWorkVersion(_current?['rowVersion']);
  String? get _notice => _offline
      ? 'Connect to refresh availability and invite employees.'
      : _error ??
            (!widget.share && _current == null && !_loading
                ? 'Refresh available employees to continue.'
                : null);

  @override
  void initState() {
    super.initState();
    _search.addListener(_invalidate);
    widget.connection?.addListener(_connectionChanged);
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!widget.share) return;
    final locale = Localizations.localeOf(context);
    if (locale == _shareLocale) return;
    _shareLocale = locale;
    if (_staff.isNotEmpty) unawaited(_reorderShareStaff(_staff, locale));
  }

  Future<void> _reorderShareStaff(List<FlightData> staff, Locale locale) async {
    final groups = await _orderedShareGroups(staff, locale);
    if (mounted &&
        widget.repository.api.isActive &&
        _shareLocale == locale &&
        identical(_staff, staff)) {
      setState(() => _shareStaff = groups);
    }
  }

  void _invalidate() {
    final search = _search.text;
    if (!mounted || search == _lastSearch) return;
    _lastSearch = search;
    _jumpRevision++;
    if (widget.share && _recipientScroll.hasClients) {
      _recipientScroll.jumpTo(0);
    }
    setState(() {});
  }

  @override
  void dispose() {
    widget.connection?.removeListener(_connectionChanged);
    _search.dispose();
    _message.dispose();
    _recipientScroll.dispose();
    super.dispose();
  }

  void _connectionChanged() {
    setState(() {
      if (!_offline) return;
      _loadRevision++;
      _current = null;
      _error = null;
      _loading = false;
    });
  }

  Future<void> _load({bool stale = false}) async {
    if (_offline) {
      setState(() => _loading = false);
      return;
    }
    final revision = ++_loadRevision;
    bool isCurrent() => mounted && revision == _loadRevision;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = (await widget.repository.detail(_flightId)).data;
      if (!isCurrent()) return;
      final api = widget.repository.api;
      final List<FlightData> staff;
      if (widget.share) {
        if (data['canShare'] != true) {
          throw const OperationsException(
            'You no longer have access to share this flight.',
            statusCode: 403,
          );
        }
        final response = await api.send(
          'GET',
          '/api/v1/masterdata/staff-members/options',
          query: {'currentStationOnly': 'true'},
        );
        final station = response.headers['x-staff-station-id']
            ?.trim()
            .toLowerCase();
        staff = flightRecords(jsonDecode(utf8.decode(response.bodyBytes)))
            .map((member) => {...member, 'staffMemberId': member['id']})
            .toList();
        if (station == null ||
            station != data['stationId'].toString().toLowerCase() ||
            staff.any(
              (member) =>
                  member['stationId'].toString().toLowerCase() != station,
            )) {
          throw const OperationsException(
            'The staff list does not match the flight station.',
          );
        }
      } else {
        if (!_canInvite(data)) {
          throw const OperationsException(
            'Invitations are unavailable for this flight.',
            statusCode: 403,
          );
        }
        staff = [
          ...flightRecords(
            await api.read('$flightsPath/$_flightId/invitation-options'),
          ),
        ];
      }
      final availableIds = <String>{};
      staff.removeWhere((member) {
        final id = member['staffMemberId'];
        return id is! String || id.isEmpty || !availableIds.add(id);
      });
      staff.sort(
        (a, b) => a['fullName'].toString().toLowerCase().compareTo(
          b['fullName'].toString().toLowerCase(),
        ),
      );
      final locale = _shareLocale;
      final Map<String, List<FlightData>> groups = widget.share
          ? await _orderedShareGroups(staff, locale)
          : const {};
      if (!isCurrent()) return;
      api.requireActive();
      setState(() {
        if (widget.share) {
          _selected.retainAll(availableIds);
        } else {
          _unavailableInvites = [
            for (final member in [..._unavailableInvites, ..._staff])
              if (_selected.contains(member['staffMemberId']) &&
                  !availableIds.contains(member['staffMemberId']))
                member,
          ];
          if (!validWorkVersion(data['rowVersion'])) {
            _error = 'Could not verify the current flight. Refresh available employees.';
          } else if (stale) {
            _error = 'The roster changed. Review the current options before sending again.';
          }
        }
        _current = data;
        _staff = staff;
        _shareStaff = groups;
      });
      if (widget.share && locale != _shareLocale && staff.isNotEmpty) {
        unawaited(_reorderShareStaff(staff, _shareLocale));
      }
    } catch (error) {
      if (isCurrent()) {
        setState(() {
          _current = null;
          if (!widget.share && _accessDenied(error)) _clearInvitationRoster();
          _error = error is OperationsException
              ? error.message
              : 'Could not load station staff.';
        });
      }
    } finally {
      if (isCurrent()) setState(() => _loading = false);
    }
  }

  bool _canInvite(FlightData data) =>
      data['isFlight'] != false &&
      data['isAdHocFlight'] != true &&
      data['isPerLanding'] != true &&
      data['isUnassignedSearchFlight'] != true &&
      !['Approved', 'PendingRtr'].contains(data['approvalStatus']);

  bool _accessDenied(Object error) =>
      error is OperationsException &&
      (error.statusCode == 401 ||
          error.statusCode == 403 ||
          error.statusCode == 404);

  void _clearInvitationRoster() {
    _current = null;
    _staff = const [];
    _unavailableInvites = const [];
    _selected.clear();
  }

  Future<void> _send() async {
    final current = _current;
    if (current == null || _sending || _loading) return;
    if (!widget.share && !_canSendInvitation) return;
    final api = widget.repository.api;
    final recipients = _selected.toList()..sort();
    FocusScope.of(context).unfocus();
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      if (widget.share) {
        _shareId ??= newWorkId();
        final message = _message.text.trim();
        _frozenShare ??= {
          'message': message.isEmpty ? null : message,
          'staffMemberIds': recipients,
        };
        await api.request(
          'PUT',
          '$flightsPath/$_flightId/shares/$_shareId',
          body: _frozenShare,
        );
      } else {
        final version = current['rowVersion'];
        await api.request(
          'POST',
          '$flightsPath/$_flightId/invite',
          ifMatch: '"$version"',
          body: {'staffMemberIds': recipients},
        );
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      if (!widget.share &&
          error is OperationsException &&
          (error.statusCode == 409 || error.statusCode == 412)) {
        await _load(stale: true);
      } else {
        setState(() {
          if (widget.share && !isFlightTransient(error)) {
            _shareId = null;
            _frozenShare = null;
          }
          if (!widget.share && _accessDenied(error)) _clearInvitationRoster();
          _error = error is OperationsException
              ? error.message
              : 'Could not send. Try again.';
        });
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _continue() {
    FocusScope.of(context).unfocus();
    setState(() => _compose = true);
  }

  @override
  Widget build(BuildContext context) {
    final insets = MediaQuery.viewInsetsOf(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final station =
        _current?['stationIata'] ??
        widget.flight['stationIata'] ??
        widget.flight['stationIataCode'];
    final title = widget.share
        ? _compose
              ? 'Share flight'
              : 'Choose recipients'
        : 'Invite employees';
    final action = widget.share
        ? _compose
              ? _frozenShare == null
                    ? 'Share'
                    : 'Retry share'
              : 'Next'
        : 'Send invite';
    final available = widget.share
        ? _current != null && !_loading && !_sending
        : _canSendInvitation;
    return Padding(
      padding: EdgeInsets.only(bottom: insets.bottom),
      child: SafeArea(
        top: false,
        child: FractionallySizedBox(
          heightFactor: .91,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(8, 0, 16, 6),
                child: Row(
                  children: [
                    if (_compose && _frozenShare == null)
                      IconButton(
                        tooltip: flightLabel(context, 'Back to recipients'),
                        onPressed: _editable
                            ? () {
                                FocusScope.of(context).unfocus();
                                setState(() => _compose = false);
                              }
                            : null,
                        icon: const BackButtonIcon(),
                      )
                    else
                      IconButton(
                        tooltip: flightLabel(context, 'Close'),
                        onPressed: _sending
                            ? null
                            : () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close),
                      ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Semantics(
                            header: true,
                            child: Text(
                              flightLabel(context, title),
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          if (!_compose && station != null)
                            Text(
                              flightLabel(
                                context,
                                '{name} station staff',
                              ).replaceFirst('{name}', station.toString()),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (_sending || _loading)
                LinearProgressIndicator(
                  semanticsLabel: flightLabel(
                    context,
                    _sending ? 'Sending' : 'Loading employees',
                  ),
                ),
              Expanded(
                child: _compose
                    ? _messageStep()
                    : _current != null
                    ? _employeeStep()
                    : ListView(children: [if (_notice != null) _errorNotice()]),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surfaceContainerLowest,
                  border: Border(top: BorderSide(color: colors.outlineVariant)),
                ),
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(16, 9, 16, 9),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: available
                          ? widget.share && !_compose
                                ? _continue
                                : _send
                          : null,
                      child: Text(flightLabel(context, action)),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _errorNotice() {
    final colors = Theme.of(context).colorScheme;
    final notice = _notice!;
    final retry = _current == null && !_offline && !_loading && !_sending
        ? TextButton(
            onPressed: _load,
            child: Text(
              flightLabel(
                context,
                _error == null ? 'Refresh available employees' : 'Retry',
              ),
            ),
          )
        : null;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
      child: Semantics(
        liveRegion: true,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.errorContainer,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(10, 8, 6, 8),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final inline =
                    constraints.maxWidth >= 300 &&
                    MediaQuery.textScalerOf(context).scale(14) <= 18;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Row(
                      spacing: 8,
                      children: [
                        ExcludeSemantics(
                          child: Icon(
                            Icons.error_outline,
                            size: 18,
                            color: colors.onErrorContainer,
                          ),
                        ),
                        Expanded(
                          child: Text(
                            flightLabel(context, notice),
                            style: TextStyle(color: colors.onErrorContainer),
                          ),
                        ),
                        if (inline) ?retry,
                      ],
                    ),
                    if (!inline) ?retry,
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _messageStep() {
    final selected = _staff
        .where((staff) => _selected.contains(staff['staffMemberId']))
        .toList();
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.all(16),
      children: [
        if (_error != null) _errorNotice(),
        FlightCard(
          flight: widget.flight,
          repository: widget.repository,
          now: DateTime.now(),
          compact: true,
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _message,
          readOnly: !_editable,
          maxLength: 2000,
          minLines: 2,
          maxLines: 5,
          decoration: InputDecoration(
            labelText: flightLabel(context, 'Message (optional)'),
            alignLabelWithHint: true,
            filled: true,
            fillColor: Theme.of(context).colorScheme.surfaceContainer,
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        Semantics(
          header: true,
          child: Text(
            flightLabel(context, 'Recipients'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        if (selected.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              flightLabel(
                context,
                'This flight will be shared with all station employees.',
              ),
            ),
          ),
        Wrap(
          spacing: 7,
          runSpacing: 6,
          children: [
            for (final person in selected)
              InputChip(
                label: Text(person['fullName'].toString()),
                onDeleted: !_editable
                    ? null
                    : () => setState(
                        () => _selected.remove(person['staffMemberId']),
                      ),
              ),
            if (_editable)
              ActionChip(
                avatar: const Icon(Icons.add, size: 18),
                label: Text(flightLabel(context, 'Add recipients')),
                onPressed: () => setState(() => _compose = false),
              ),
          ],
        ),
      ],
    );
  }

  Widget _employeeStep() {
    final numbers = MaterialLocalizations.of(context);
    final selection = widget.share
        ? _selected.isEmpty
              ? flightLabel(context, 'All station employees')
              : flightLabel(context, '{count} of {total} selected')
                    .replaceFirst(
                      '{count}',
                      numbers.formatDecimal(_selected.length),
                    )
                    .replaceFirst(
                      '{total}',
                      numbers.formatDecimal(_staff.length),
                    )
        : flightLabel(
            context,
            '{count} selected',
          ).replaceFirst('{count}', numbers.formatDecimal(_selected.length));
    final term = _search.text.trim().toLowerCase();
    bool matches(FlightData person) => [
      person['fullName'],
      person['employeeId'],
      person['manpowerTypeName'],
    ].any((value) => (flightText(value) ?? '').toLowerCase().contains(term));
    if (!widget.share) {
      final rows = <Widget>[];
      String? lastLetter;
      for (final person in _staff.where(matches)) {
        if (person['staffMemberId'] is! String) continue;
        final name =
            flightText(person['fullName']) ?? flightLabel(context, 'Employee');
        final letter = name.characters.first.toUpperCase();
        if (letter != lastLetter) rows.add(_employeeHeading(letter));
        lastLetter = letter;
        rows.add(_employeeTile(person));
      }
      return ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: [
          if (_error != null) _errorNotice(),
          if (_unavailableInvites.isNotEmpty) ...[
            _employeeHeading(flightLabel(context, 'Review selections')),
            for (final person in _unavailableInvites)
              _employeeTile(person, unavailable: true),
          ],
          ..._employeeHeader(selection),
          if (rows.isEmpty) _emptyEmployees(term) else ...rows,
        ],
      );
    }

    final groups = <String, List<FlightData>>{};
    for (final MapEntry(key: letter, value: employees) in _shareStaff.entries) {
      final visible = term.isEmpty
          ? employees
          : employees.where(matches).toList();
      if (visible.isNotEmpty) groups[letter] = visible;
    }
    final letters = groups.keys.toList();
    _recipientAnchors.removeWhere((letter, _) => !groups.containsKey(letter));
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: math.max(
                constraints.maxHeight * .6,
                constraints.maxHeight - 120,
              ),
            ),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: _employeeHeader(selection, sections: letters),
              ),
            ),
          ),
          Expanded(child: _recipientList(groups, letters, term)),
        ],
      ),
    );
  }

  List<Widget> _employeeHeader(
    String selection, {
    List<String> sections = const [],
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final label = flightLabel(context, 'Find an employee');
    final selectedCount = Text(
      selection,
      style: theme.textTheme.labelLarge?.copyWith(
        color: colors.onSurfaceVariant,
      ),
    );
    return [
      if (widget.share && _error != null) _errorNotice(),
      Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 4),
        child: Row(
          children: [
            Expanded(
              child: theme.platform == TargetPlatform.iOS
                  ? CupertinoSearchTextField(
                      controller: _search,
                      placeholder: label,
                      placeholderStyle: theme.textTheme.bodyLarge?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                      itemColor: colors.onSurfaceVariant,
                      backgroundColor: colors.surfaceContainer,
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        6,
                        11,
                        6,
                        11,
                      ),
                    )
                  : TextField(
                      controller: _search,
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: label,
                        prefixIcon: const Icon(Icons.search),
                        filled: true,
                        fillColor: colors.surfaceContainer,
                        enabledBorder: const OutlineInputBorder(
                          borderRadius: BorderRadius.all(Radius.circular(12)),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
            ),
            if (sections.length > 1) ...[
              const SizedBox(width: 8),
              IconButton(
                tooltip: flightLabel(context, 'Jump to section'),
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                icon: const Icon(Icons.sort_by_alpha_rounded),
                onPressed: _editable
                    ? () => _chooseRecipientSection(sections)
                    : null,
              ),
            ],
          ],
        ),
      ),
      if (widget.share)
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 9, 16, 9),
          child: selectedCount,
        )
      else
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 12, 0),
          child: OverflowBar(
            alignment: MainAxisAlignment.spaceBetween,
            overflowAlignment: OverflowBarAlignment.start,
            spacing: 8,
            children: [
              selectedCount,
              TextButton.icon(
                onPressed: _editable ? _load : null,
                icon: const Icon(Icons.refresh),
                label: Text(
                  flightLabel(context, 'Refresh available employees'),
                ),
              ),
            ],
          ),
        ),
      if (_selected.isNotEmpty)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              for (final person in _staff.where(
                (person) => _selected.contains(person['staffMemberId']),
              ))
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 6),
                  child: InputChip(
                    label: Text(person['fullName'].toString()),
                    onDeleted: !_editable
                        ? null
                        : () => setState(
                            () => _selected.remove(person['staffMemberId']),
                          ),
                  ),
                ),
            ],
          ),
        ),
    ];
  }

  Widget _employeeHeading(String letter, {GlobalKey? anchor}) => Padding(
    key: anchor,
    padding: const EdgeInsetsDirectional.fromSTEB(16, 13, 16, 3),
    child: Semantics(
      header: true,
      child: Text(
        letter,
        key: anchor == null
            ? null
            : ValueKey('share-recipient-heading:$letter'),
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
  );

  Widget _employeeTile(FlightData person, {bool unavailable = false}) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final name =
        flightText(person['fullName']) ?? flightLabel(context, 'Employee');
    final id = person['staffMemberId'] as String;
    return CheckboxListTile(
      key: unavailable
          ? ValueKey('unavailable-invitee:$id')
          : widget.share
          ? ValueKey('share-recipient:$id')
          : null,
      contentPadding: const EdgeInsetsDirectional.fromSTEB(16, 3, 13, 3),
      selectedTileColor: colors.surfaceContainer,
      selected: _selected.contains(id),
      value: _selected.contains(id),
      onChanged: !_editable
          ? null
          : (selected) => setState(() {
              if (unavailable) {
                _selected.remove(id);
                _unavailableInvites.remove(person);
              } else if (selected == true) {
                _selected.add(id);
              } else {
                _selected.remove(id);
              }
            }),
      secondary: ExcludeSemantics(
        child: CircleAvatar(
          radius: 19,
          backgroundColor: colors.surfaceContainerHigh,
          child: Text(
            name
                .split(RegExp(r'\s+'))
                .take(2)
                .map((part) => part.characters.first)
                .join()
                .toUpperCase(),
            style: theme.textTheme.labelLarge?.copyWith(color: colors.primary),
          ),
        ),
      ),
      title: Text(
        name,
        style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        unavailable
            ? flightLabel(context, 'No longer available. Clear this selection.')
            : [
                ?flightText(person['employeeId']),
                ?flightText(person['manpowerTypeName']),
              ].join(' · '),
        style: theme.textTheme.bodySmall?.copyWith(
          color: unavailable ? colors.error : colors.onSurfaceVariant,
        ),
      ),
    );
  }

  Widget _emptyEmployees(String term) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Text(
        flightLabel(
          context,
          term.isEmpty ? 'No eligible employees' : 'No matching employees',
        ),
        textAlign: TextAlign.center,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  Widget _recipientList(
    Map<String, List<FlightData>> groups,
    List<String> letters,
    String term,
  ) {
    final slivers = <Widget>[];
    var employeeCount = 0;
    for (final MapEntry(key: letter, value: employees) in groups.entries) {
      slivers.add(
        SliverToBoxAdapter(
          child: _employeeHeading(
            letter,
            anchor: _recipientAnchors.putIfAbsent(letter, () => GlobalKey()),
          ),
        ),
      );
      slivers.add(
        SliverList(
          delegate: SliverChildBuilderDelegate(
            (context, index) => _employeeTile(employees[index]),
            childCount: employees.length,
            semanticIndexOffset: employeeCount,
          ),
        ),
      );
      employeeCount += employees.length;
    }
    if (groups.isEmpty) {
      slivers.add(SliverToBoxAdapter(child: _emptyEmployees(term)));
    }
    slivers.add(const SliverPadding(padding: EdgeInsets.only(bottom: 16)));

    return LayoutBuilder(
      builder: (context, constraints) {
        final indexHeight = math.max(48.0, letters.length * 18.0);
        final showIndex =
            _editable &&
            letters.length > 1 &&
            constraints.maxWidth >= 280 &&
            constraints.maxHeight >= indexHeight &&
            MediaQuery.textScalerOf(context).scale(12) <= 16;
        return Row(
          children: [
            Expanded(
              child: CustomScrollView(
                key: const PageStorageKey('share-recipient-list'),
                controller: _recipientScroll,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                semanticChildCount: employeeCount,
                slivers: slivers,
              ),
            ),
            if (showIndex)
              SectionIndex(
                hitTargetKey: const ValueKey('share-recipient-index'),
                letters: letters,
                height: indexHeight,
                onJump: (letter) => unawaited(_jumpToRecipientSection(letter)),
              ),
          ],
        );
      },
    );
  }

  Future<void> _jumpToRecipientSection(String letter) async {
    final anchor = _recipientAnchors[letter]?.currentContext;
    if (!_editable || anchor == null) return;
    final revision = ++_jumpRevision;
    FocusManager.instance.primaryFocus?.unfocus();
    await Scrollable.ensureVisible(anchor);
    // A lazy section can refine its estimated height after entering the viewport.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || revision != _jumpRevision || _compose) return;
    final visibleAnchor = _recipientAnchors[letter]?.currentContext;
    if (visibleAnchor != null && visibleAnchor.mounted) {
      await Scrollable.ensureVisible(visibleAnchor);
    }
  }

  Future<void> _chooseRecipientSection(List<String> sections) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final title = flightLabel(context, 'Jump to section');
    final apple = Theme.of(context).platform == TargetPlatform.iOS;
    final String? letter;
    if (apple) {
      letter = await showCupertinoModalPopup<String>(
        context: context,
        builder: (sheet) => CupertinoActionSheet(
          key: const ValueKey('share-recipient-sections'),
          title: Text(title),
          actions: [
            for (final section in sections)
              CupertinoActionSheetAction(
                onPressed: () => Navigator.pop(sheet, section),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Center(child: Text(section)),
                ),
              ),
          ],
          cancelButton: CupertinoActionSheetAction(
            onPressed: () => Navigator.pop(sheet),
            child: Text(MaterialLocalizations.of(sheet).cancelButtonLabel),
          ),
        ),
      );
    } else {
      letter = await showModalBottomSheet<String>(
        context: context,
        useSafeArea: true,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (sheet) => FractionallySizedBox(
          heightFactor: .65,
          child: SafeArea(
            top: false,
            child: ListView.builder(
              key: const ValueKey('share-recipient-sections'),
              itemCount: sections.length + 1,
              itemBuilder: (context, index) => index == 0
                  ? ListTile(title: Semantics(header: true, child: Text(title)))
                  : ListTile(
                      minTileHeight: 48,
                      title: Text(sections[index - 1]),
                      onTap: () => Navigator.pop(sheet, sections[index - 1]),
                    ),
            ),
          ),
        ),
      );
    }
    if (mounted && letter != null) await _jumpToRecipientSection(letter);
  }
}

final _letterInitial = RegExp(r'^\p{L}', unicode: true);
final _arabicInitial = RegExp(r'^\p{Script=Arabic}', unicode: true);
const _recipientOrdering = OptionalMethodChannel(
  'nags.operations/recipient-order',
);

Future<Map<String, List<FlightData>>> _orderedShareGroups(
  List<FlightData> employees,
  Locale locale,
) async {
  if (employees.isEmpty) return const {};
  try {
    final raw = await _recipientOrdering
        .invokeMethod<Object?>('groupRoster', {
          'locale': locale.toLanguageTag(),
          'recipients': [
            for (final employee in employees)
              {
                'id': employee['staffMemberId'],
                'name': flightText(employee['fullName']) ?? '',
                'employeeId': flightText(employee['employeeId']) ?? '',
              },
          ],
        })
        .timeout(const Duration(seconds: 1), onTimeout: () => null);
    if (_validatedShareGroups(employees, raw) case final groups?) return groups;
  } on PlatformException {
    // The picker remains available when native ordering is unavailable.
  }
  return _fallbackShareGroups(employees, locale);
}

Map<String, List<FlightData>>? _validatedShareGroups(
  List<FlightData> employees,
  Object? raw,
) {
  if (raw is! List) return null;
  final byId = {
    for (final employee in employees) employee['staffMemberId']: employee,
  };
  final groups = <String, List<FlightData>>{};
  for (final entry in raw) {
    if (entry case {'letter': final String letter, 'ids': final List ids}
        when (letter == '#' || _letterInitial.hasMatch(letter)) &&
            !groups.containsKey(letter) &&
            ids.isNotEmpty) {
      final members = <FlightData>[];
      for (final id in ids) {
        final member = byId.remove(id);
        if (member == null) return null;
        members.add(member);
      }
      groups[letter] = members;
    } else {
      return null;
    }
  }
  return byId.isEmpty ? groups : null;
}

Map<String, List<FlightData>> _fallbackShareGroups(
  Iterable<FlightData> employees,
  Locale locale,
) {
  final groups = <String, List<FlightData>>{};
  for (final employee in employees) {
    final name = flightText(employee['fullName']) ?? '';
    final initial = _letterInitial.hasMatch(name)
        ? String.fromCharCode(name.runes.first).toUpperCase()
        : '#';
    (groups[initial] ??= []).add(employee);
  }
  final order = groups.keys.toList()
    ..sort((first, second) {
      if (first == '#') return second == '#' ? 0 : 1;
      if (second == '#') return -1;
      if (locale.languageCode == 'ar') {
        final firstArabic = _arabicInitial.hasMatch(first);
        final secondArabic = _arabicInitial.hasMatch(second);
        if (firstArabic != secondArabic) return firstArabic ? -1 : 1;
      }
      return first.compareTo(second);
    });
  return {
    for (final letter in order)
      letter: groups[letter]!..sort(_compareRecipients),
  };
}

int _compareRecipients(FlightData first, FlightData second) {
  String value(FlightData row, String key) =>
      flightText(row[key])?.toLowerCase() ?? '';
  final names = value(first, 'fullName').compareTo(value(second, 'fullName'));
  if (names != 0) return names;
  final numbers = value(
    first,
    'employeeId',
  ).compareTo(value(second, 'employeeId'));
  if (numbers != 0) return numbers;
  return (first['staffMemberId'] as String).compareTo(
    second['staffMemberId'] as String,
  );
}
