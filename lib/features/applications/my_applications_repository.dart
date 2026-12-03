import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/navigation/workspace_session.dart';
import 'compensation_offer.dart';
import 'hiring_membership_status.dart';

const _applicationsKey = ('job_seeker', 'applications');
const _completeApplicationsKey = ('job_seeker', 'complete-applications');

bool isMyApplicationsCacheKey(Object key) =>
    key == _applicationsKey || key == _completeApplicationsKey;

enum MyApplicationStatus {
  submitted('Applied'),
  shortlisted('Shortlisted'),
  interview('Interview'),
  offered('Offered'),
  hired('Hired'),
  rejected('Rejected'),
  declined('Declined'),
  withdrawn('Withdrawn');

  const MyApplicationStatus(this.label);
  final String label;
  bool get completed =>
      const [hired, rejected, declined, withdrawn].contains(this);

  /// Recruitment state only: Hired does not mean the worker's shifts are done.
  String? get lifecycleExplanation => switch (this) {
    offered => 'The worker can accept or decline this offer before hiring. Withdrawal remains a separate pre-hire action.',
    hired => 'Use My Work Shifts to review assignments and request closure when eligible.',
    declined => 'The worker declined the offer before hiring. This is separate from withdrawing an application.',
    withdrawn => 'The worker withdrew the application before hiring. This is separate from declining an offer.',
    _ => null,
  };
}

enum ApplicationResponseAction {
  acceptOffer('accept_offer', 'Accept Offer', MyApplicationStatus.hired),
  declineOffer('decline_offer', 'Decline Offer', MyApplicationStatus.declined),
  withdraw('withdraw', 'Withdraw Application', MyApplicationStatus.withdrawn);

  const ApplicationResponseAction(this.wireName, this.label, this.result);
  final String wireName;
  final String label;
  final MyApplicationStatus result;
  String get confirmationMessage => switch (this) {
    acceptOffer => 'Accept this offer and change the application status to Hired? After hiring, you cannot withdraw the application or decline this offer. Work shifts are managed separately.',
    declineOffer => 'Decline this offer before hiring and change the application status to Declined? This does not withdraw the application or cancel a hired arrangement. The current workflow cannot undo this decision.',
    withdraw => 'Withdraw this application before hiring and change its status to Withdrawn? This is separate from declining an offer or ending a hired arrangement. Withdrawal is final and cannot be undone through the current workflow.',
  };
  bool allowed(MyApplicationStatus status) => this == withdraw
      ? const [
          MyApplicationStatus.submitted,
          MyApplicationStatus.shortlisted,
          MyApplicationStatus.interview,
          MyApplicationStatus.offered,
        ].contains(status)
      : status == MyApplicationStatus.offered;
}

/// The ten-column projection returned by list_my_job_applications.
class MyJobApplication {
  MyJobApplication(Map<String, dynamic> row)
    : fields = Map.unmodifiable(row),
      id = _requiredText(row, 'application_id'),
      jobId = _requiredText(row, 'job_id'),
      jobTitle = _requiredText(row, 'job_title'),
      companyName = _requiredText(row, 'company_name'),
      resumeId = row['resume_id'] as String?,
      coverNote = row['cover_note'] as String?,
      appliedAt = DateTime.parse(_requiredText(row, 'applied_at')),
      updatedAt = DateTime.parse(_requiredText(row, 'updated_at')),
      withdrawnAt = row['withdrawn_at'] == null
          ? null
          : DateTime.parse(row['withdrawn_at'] as String),
      status = MyApplicationStatus.values.firstWhere(
        (status) => status.name == row['status'],
        orElse: () =>
            throw const FormatException('Unrecognized application status.'),
      );
  final Map<String, dynamic> fields;
  final String id, jobId;
  final String jobTitle, companyName;
  final String? resumeId, coverNote;
  final DateTime appliedAt, updatedAt;
  final DateTime? withdrawnAt;
  final MyApplicationStatus status;

  static String _requiredText(Map<String, dynamic> row, String key) {
    final value = row[key];
    if (value is! String || value.isEmpty) {
      throw FormatException('Missing application field: $key.');
    }
    return value;
  }
}

abstract class MyApplicationsSource {
  String? get userId;
  Stream<String?> get accountChanges;
  Future<List<Map<String, dynamic>>> list();
  Future<List<Map<String, dynamic>>> history(String applicationId);
  Future<String> respond(String applicationId, String action);
  Future<Map<String, dynamic>?> currentCompensationOffer(String applicationId);
  Future<void> acceptCompensationOffer(
    String applicationId,
    String offerId,
    int offerVersion,
  );
}

typedef MyApplicationSnapshot = ({
  List<Map<String, dynamic>> rows,
  bool complete,
});

abstract interface class CompleteMyApplicationsSource {
  Future<MyApplicationSnapshot> listSnapshot();
}

/// Marker for transports that send the exact versioned Offer identity.
/// Wrappers with additional acceptance side effects must opt in explicitly.
abstract interface class ExactVersionCompensationOfferSource {
  Future<void> acceptCompensationOffer(
    String applicationId,
    String offerId,
    int offerVersion,
  );
}

class SupabaseMyApplicationsSource
    implements
        MyApplicationsSource,
        ExactVersionCompensationOfferSource,
        CompleteMyApplicationsSource {
  SupabaseMyApplicationsSource(this.client);
  final SupabaseClient client;
  @override
  Future<String> respond(String applicationId, String action) async {
    final requestActor = userId;
    if (!ApplicationResponseAction.values.any(
      (value) => value.wireName == action,
    )) {
      throw StateError('This application action is unavailable.');
    }
    if (action == ApplicationResponseAction.acceptOffer.wireName) {
      final actor = userId;
      final versionedOffer = await currentCompensationOffer(applicationId);
      if (userId != actor) {
        throw StateError('Your session changed. Refresh the application.');
      }
      if (versionedOffer != null) {
        throw StateError(
          'Accept this Offer using its exact displayed version.',
        );
      }
    }
    final result = await client.rpc(
      'respond_to_job_application',
      params: {'p_application_id': applicationId, 'p_action': action},
    );
    if (result is! String) {
      throw const FormatException('Invalid application response.');
    }
    if (requestActor == userId) {
      workspaceSession(client).invalidate(isMyApplicationsCacheKey);
    }
    return result;
  }

  @override
  Future<Map<String, dynamic>?> currentCompensationOffer(
    String applicationId,
  ) async {
    final result = await client.rpc(
      'get_my_current_application_compensation_offer_v1',
      params: {'p_application_id': applicationId},
    );
    if (result == null) return null;
    if (result is! Map) {
      throw const FormatException('Invalid compensation offer response.');
    }
    return Map<String, dynamic>.from(result);
  }

  @override
  Future<void> acceptCompensationOffer(
    String applicationId,
    String offerId,
    int offerVersion,
  ) async {
    final requestActor = userId;
    final result = await client.rpc(
      'accept_application_compensation_offer_v1',
      params: {
        'p_application_id': applicationId,
        'p_offer_id': offerId,
        'p_offer_version': offerVersion,
      },
    );
    if (result is! Map ||
        result['application_id'] != applicationId ||
        result['offer_id'] != offerId ||
        result['offer_version'] != offerVersion ||
        result['status'] != 'hired' ||
        result['accepted'] != true) {
      throw const FormatException('Invalid compensation acceptance response.');
    }
    if (requestActor == userId) {
      workspaceSession(client).invalidate(isMyApplicationsCacheKey);
    }
  }

  @override
  String? get userId => client.auth.currentUser?.id;
  @override
  Stream<String?> get accountChanges =>
      client.auth.onAuthStateChange.map((event) => event.session?.user.id);
  @override
  Future<List<Map<String, dynamic>>> list() async {
    final rows = await client.rpc('list_my_job_applications');
    return (rows as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  @override
  Future<MyApplicationSnapshot> listSnapshot() async {
    final actor = userId;
    final rows = <Map<String, dynamic>>[];
    final ids = <String>{};
    int? total;
    while (total == null || rows.length < total) {
      if (actor == null || actor != userId) {
        throw StateError('Your session changed. Refresh your applications.');
      }
      try {
        final page = await client
            .rpc<List<dynamic>>('list_my_job_applications')
            .order('application_id', ascending: true)
            .range(rows.length, rows.length + 199)
            .count(CountOption.exact);
        if (total != null && total != page.count) break;
        total = page.count;
        if (page.data.isEmpty) break;
        final batch = page.data
            .cast<Map>()
            .map(Map<String, dynamic>.from)
            .toList();
        if (batch.any((row) {
              final id = row['application_id'];
              return id is! String || id.isEmpty || !ids.add(id);
            }) ||
            rows.length + batch.length > total) {
          return (rows: rows, complete: false);
        }
        rows.addAll(batch);
      } on TypeError {
        // A missing or unreadable Content-Range cannot prove completeness.
        if (total == null && actor == userId) {
          return (rows: await list(), complete: false);
        }
        break;
      }
    }
    return (rows: rows, complete: total == rows.length);
  }

  @override
  Future<List<Map<String, dynamic>>> history(String applicationId) async {
    final rows = await client.rpc(
      'list_application_history',
      params: {'p_application_id': applicationId},
    );
    return (rows as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }
}

class ApplicationHistoryEvent {
  ApplicationHistoryEvent(Map<String, dynamic> row)
    : id = row['history_id'] as String,
      previousStatus = row['previous_status'] == null
          ? null
          : _status(row['previous_status']),
      newStatus = _status(row['new_status']),
      changedBy = row['changed_by'] as String?,
      changedByName = row['changed_by_name'] as String?,
      note = row['note'] as String?,
      changedAt = DateTime.parse(row['changed_at'] as String);
  final String id;
  final MyApplicationStatus? previousStatus;
  final MyApplicationStatus newStatus;
  final String? changedBy, changedByName, note;
  final DateTime changedAt;
  Object get _content => (
    id,
    previousStatus,
    newStatus,
    changedBy,
    changedByName,
    note,
    changedAt,
  );

  static MyApplicationStatus _status(dynamic value) =>
      MyApplicationStatus.values.firstWhere(
        (status) => status.name == value,
        orElse: () =>
            throw const FormatException('Unrecognized history status.'),
      );
}

/// Per-route details: ownership is established from the seeker's RPC list before
/// requesting history, including on direct URLs and after an account switch.
class MyApplicationDetailsRepository extends ChangeNotifier {
  MyApplicationDetailsRepository(
    this.source,
    this.applicationId, {
    this.compensationOffersEnabled = p03CompensationOffersEnabled,
  }) : _actor = source.userId {
    _subscription = source.accountChanges.listen((id) {
      if (id == _actor) return;
      _clear();
      if (id != null) load();
    });
  }
  final MyApplicationsSource source;
  final bool compensationOffersEnabled;
  final String applicationId;
  late final StreamSubscription<String?> _subscription;
  String? _actor;
  int _generation = 0;
  bool _disposed = false;
  bool loading = true, historyLoading = false;
  bool responding = false;
  String? responseError;
  bool offerLoading = false;
  String? offerError;
  CompensationOffer? _compensationOffer;
  CompensationOffer? get compensationOffer =>
      source.userId == _actor ? _compensationOffer : null;
  bool get canAcceptOffer =>
      !offerLoading &&
      offerError == null &&
      (compensationOffer == null ||
          compensationOffersEnabled &&
              source is ExactVersionCompensationOfferSource);
  int _sessionVersion = 0;
  int get sessionVersion => _sessionVersion;
  int _membershipReadVersion = 0;
  int get membershipReadVersion => _membershipReadVersion;

  bool currentSession(int version) =>
      !_disposed &&
      version == _sessionVersion &&
      _actor != null &&
      source.userId == _actor;
  String? error, historyError;
  MyJobApplication? _application;
  List<ApplicationHistoryEvent> _history = [];
  Future<void>? _pendingDetailsLoad;
  MyJobApplication? get application =>
      source.userId == _actor ? _application : null;
  List<ApplicationHistoryEvent> get events =>
      source.userId == _actor ? List.unmodifiable(_history) : const [];
  bool _current(int generation, String? actor) =>
      !_disposed && generation == _generation && source.userId == actor;

  void _clear() {
    ++_sessionVersion;
    responding = false;
    responseError = null;
    ++_generation;
    _pendingDetailsLoad = null;
    _actor = source.userId;
    _clearDetails();
    error = 'Your session changed. Refresh to view this application.';
    notifyListeners();
  }

  Future<void> load({bool quietly = false}) async {
    if (responding) return;
    return _load(quietly: quietly);
  }

  Future<void> _load({bool quietly = false}) async {
    if (_disposed) return;
    if (source.userId != _actor) _clear();
    final pending = _pendingDetailsLoad;
    if (pending != null) return pending;
    final generation = ++_generation;
    final actor = _actor;
    final background = quietly && _application != null;
    final completion = Completer<void>();
    final request = completion.future;
    _pendingDetailsLoad = request;
    completion.complete(
      _loadDetails(generation, actor, quietly: background).whenComplete(() {
        if (identical(_pendingDetailsLoad, request)) _pendingDetailsLoad = null;
      }),
    );
    return request;
  }

  Future<void> _loadDetails(
    int generation,
    String? actor, {
    required bool quietly,
  }) async {
    final before = _displayedDetails;
    if (!quietly) {
      _clearDetails();
      loading = true;
      error = null;
      notifyListeners();
    }
    try {
      if (actor == null) throw StateError('Sign in to view this application.');
      final rows = await source.list();
      if (!_current(generation, actor)) return;
      final row = rows
          .where((row) => row['application_id'] == applicationId)
          .firstOrNull;
      final selected = row == null
          ? null
          : mapEquals(_application?.fields, row)
          ? _application
          : MyJobApplication(row);
      final readsOffer =
          selected?.status == MyApplicationStatus.offered ||
          compensationOffersEnabled &&
              selected?.status == MyApplicationStatus.hired;
      if (selected == null) {
        _clearDetails();
        if (before != _displayedDetails || !quietly) notifyListeners();
        return;
      }

      if (!quietly) {
        _application = selected;
        _updateMembershipReadVersion(selected);
        loading = false;
        historyLoading = true;
        offerLoading = readsOffer;
        notifyListeners();
      }

      // Recheck both supporting records even when the application row is
      // unchanged. A revised offer or history update can arrive independently.
      // Publish the background result together so old terms never appear under
      // a newly loaded status.
      final (history, offer) = await (
        _readHistory(),
        _readOffer(readsOffer ? selected.status : null),
      ).wait;
      if (!_current(generation, actor)) return;
      _applyHistory(history, quietly: quietly);
      _applyOffer(
        offer,
        retainExisting: quietly && selected.status == _application?.status,
      );
      _application = selected;
      if (quietly) _updateMembershipReadVersion(selected);
      historyLoading = offerLoading = false;
      error = null;
      if (before != _displayedDetails || !quietly) notifyListeners();
    } catch (failure) {
      if (!_current(generation, actor)) return;
      final accessLost =
          failure is StateError || workspaceAccessDenied(failure);
      if (accessLost) _clearDetails();
      if (!quietly || _application == null || accessLost) {
        error = 'Unable to load this application. Please retry.';
        loading = false;
        notifyListeners();
      }
    }
  }

  Object get _displayedDetails => (
    _application,
    _history,
    _compensationOffer,
    error,
    historyError,
    offerError,
    _membershipReadVersion,
  );

  void _updateMembershipReadVersion(MyJobApplication selected) {
    if (selected.status == MyApplicationStatus.hired &&
        source is HiringMembershipStatusSource) {
      _membershipReadVersion++;
    }
  }

  void _clearDetails() {
    _application = null;
    _history = [];
    _compensationOffer = null;
    loading = historyLoading = offerLoading = false;
    _historyLoaded = false;
    historyError = null;
    offerError = null;
  }

  Future<({CompensationOffer? value, Object? failure})> _readOffer(
    MyApplicationStatus? status,
  ) async {
    try {
      final row = status == null
          ? null
          : await source.currentCompensationOffer(applicationId);
      final offer = row == null ? null : CompensationOffer.fromJson(row);
      if (offer != null) {
        if (offer.applicationId != applicationId ||
            status == MyApplicationStatus.offered &&
                (!offer.isCurrent || offer.isAccepted) ||
            status == MyApplicationStatus.hired && !offer.isAccepted) {
          throw const FormatException(
            'Offer does not match this application state.',
          );
        }
      }
      return (value: offer, failure: null);
    } catch (failure) {
      return (value: null, failure: failure);
    }
  }

  void _applyOffer(
    ({CompensationOffer? value, Object? failure}) result, {
    required bool retainExisting,
  }) {
    if (result.failure case final failure?) {
      if (!retainExisting || workspaceAccessDenied(failure)) {
        _compensationOffer = null;
      }
      offerError =
          'Unable to verify the current Offer. Refresh before responding.';
      return;
    }
    final offer = result.value;
    final previous = _compensationOffer;
    if (offer == null ||
        previous?.offerId != offer.offerId ||
        previous?.version != offer.version ||
        previous?.isCurrent != offer.isCurrent ||
        previous?.isAccepted != offer.isAccepted) {
      _compensationOffer = offer;
    }
    offerError = null;
  }

  Future<void> respond(MyJobApplication selected, String action) async {
    final version = _sessionVersion;
    final choice = ApplicationResponseAction.values
        .where((a) => a.wireName == action)
        .firstOrNull;
    if (!currentSession(version) ||
        responding ||
        loading ||
        choice == ApplicationResponseAction.acceptOffer && !canAcceptOffer ||
        application?.id != selected.id ||
        application?.status != selected.status ||
        choice == null ||
        !choice.allowed(selected.status)) {
      throw StateError('This action is unavailable. Refresh the application.');
    }
    responding = true;
    responseError = null;
    final confirmedOffer = _compensationOffer;
    notifyListeners();
    if (_pendingDetailsLoad case final pending?) await pending;
    if (!currentSession(version)) return;
    if (application?.id != selected.id ||
        application?.status != selected.status ||
        choice == ApplicationResponseAction.acceptOffer &&
            (!canAcceptOffer ||
                !identical(confirmedOffer, _compensationOffer))) {
      responding = false;
      responseError = 'The application or offer changed. Review it again.';
      notifyListeners();
      return;
    }

    Object? failure;
    try {
      // Display status from the subsequent owned application read; the RPC
      // contract does not prescribe the contents of its text acknowledgement.
      if (choice == ApplicationResponseAction.acceptOffer &&
          compensationOffersEnabled &&
          _compensationOffer != null) {
        if (source is! ExactVersionCompensationOfferSource) {
          throw StateError(
            'Exact-version acceptance is unavailable with this hiring workflow.',
          );
        }
        final offer = _compensationOffer!;
        await (source as ExactVersionCompensationOfferSource)
            .acceptCompensationOffer(
              applicationId,
              offer.offerId,
              offer.version,
            );
      } else {
        await source.respond(applicationId, action);
      }
    } catch (error) {
      failure = error;
    }
    if (!currentSession(version)) return;
    // Reconcile success and conflicts with authoritative status and history.
    // Keep the mutation locked throughout this refresh.
    await _load();
    if (!currentSession(version)) return;
    responding = false;
    if (failure != null) {
      responseError = failure is PostgrestException && failure.code == '42501'
          ? 'Application access denied. Check your signed-in account.'
          : 'Unable to confirm this action. Review the refreshed status before retrying.';
    }
    notifyListeners();
  }

  bool _historyLoaded = false;

  Future<({List<ApplicationHistoryEvent>? value, Object? failure})>
  _readHistory() async {
    try {
      final rows = await source.history(applicationId);
      return (
        value: rows.map(ApplicationHistoryEvent.new).toList(),
        failure: null,
      );
    } catch (failure) {
      return (value: null, failure: failure);
    }
  }

  void _applyHistory(
    ({List<ApplicationHistoryEvent>? value, Object? failure}) result, {
    required bool quietly,
  }) {
    if (result.value case final events?) {
      // The RPC supplies oldest-first ordering; retain it without inferred events.
      if (_history.length != events.length ||
          events.indexed.any(
            (event) => _history[event.$1]._content != event.$2._content,
          )) {
        _history = events;
      }
      _historyLoaded = true;
      historyError = null;
    } else {
      if (workspaceAccessDenied(result.failure!)) {
        if (_history.isNotEmpty) _history = [];
        _historyLoaded = false;
      }
      if (!quietly || !_historyLoaded) {
        historyError = 'Unable to load status history. Please retry.';
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    ++_sessionVersion;
    ++_generation;
    _subscription.cancel();
    super.dispose();
  }
}

class MyApplicationsRepository extends ChangeNotifier {
  MyApplicationsRepository(this.source, {this.verifyCompleteness = false})
    : _actorId = source.userId {
    _subscription = source.accountChanges.listen((id) {
      if (id == _actorId) return;
      reset();
      if (id != null) load();
    });
  }
  final MyApplicationsSource source;
  final bool verifyCompleteness;
  bool _complete = false;
  bool get complete => loaded && source.userId == _actorId && _complete;
  late final StreamSubscription<String?> _subscription;
  String? _actorId;
  int _generation = 0;
  bool _disposed = false;
  bool loading = false, loaded = false;
  String? error;
  final List<MyJobApplication> _applications = [];
  List<MyJobApplication> get applications =>
      source.userId == _actorId ? List.unmodifiable(_applications) : const [];

  List<MyJobApplication> search({
    String query = '',
    String tab = 'All',
    String status = '',
    String sort = 'Newest',
  }) {
    final rows = applications
        .where(
          (a) =>
              '${a.jobTitle} ${a.companyName}'.toLowerCase().contains(
                query.trim().toLowerCase(),
              ) &&
              (status.isEmpty || a.status.name == status) &&
              (tab == 'All' ||
                  (tab == 'Completed'
                      ? a.status.completed
                      : !a.status.completed)),
        )
        .toList();
    rows.sort((a, b) {
      final byDate = a.appliedAt.compareTo(b.appliedAt);
      final order = byDate == 0 ? a.id.compareTo(b.id) : byDate;
      return sort == 'Oldest' ? order : -order;
    });
    return rows;
  }

  Future<void> load({bool reuseFresh = false}) async {
    if (_disposed) return;
    if (source.userId != _actorId) reset();
    if (loading) return;
    final actor = source.userId;
    final generation = ++_generation;
    loading = true;
    error = null;
    final reader = source;
    final memory = reader is SupabaseMyApplicationsSource
        ? workspaceSession(reader.client)
        : null;
    final key = verifyCompleteness
        ? _completeApplicationsKey
        : _applicationsKey;
    final cached = reuseFresh && !loaded
        ? memory?.peek<MyApplicationSnapshot>(key) ??
              (!verifyCompleteness
                  ? memory?.peek<MyApplicationSnapshot>(
                      _completeApplicationsKey,
                    )
                  : null)
        : null;
    if (cached != null) {
      try {
        _applySnapshot(cached);
      } on Object {
        memory?.invalidate(isMyApplicationsCacheKey);
      }
    }
    notifyListeners();
    try {
      if (actor == null) throw StateError('Sign in to view your applications.');
      final MyApplicationSnapshot snapshot;
      if (memory != null && reader is SupabaseMyApplicationsSource) {
        final complete = reuseFresh && !verifyCompleteness
            ? memory.peek<MyApplicationSnapshot>(
                _completeApplicationsKey,
                maxAge: workspaceFreshness,
              )
            : null;
        snapshot =
            (complete?.complete == true ? complete : null) ??
            await memory.read<MyApplicationSnapshot>(
              key,
              verifyCompleteness
                  ? reader.listSnapshot
                  : () async => (rows: await reader.list(), complete: false),
              freshFor: reuseFresh ? workspaceFreshness : Duration.zero,
            );
      } else if (verifyCompleteness && reader is CompleteMyApplicationsSource) {
        snapshot = await (reader as CompleteMyApplicationsSource)
            .listSnapshot();
      } else {
        snapshot = (rows: await reader.list(), complete: false);
      }
      if (_disposed || generation != _generation || source.userId != actor) {
        return;
      }
      if (!identical(cached, snapshot) || !loaded) _applySnapshot(snapshot);
    } catch (failure) {
      if (_disposed || generation != _generation || source.userId != actor) {
        return;
      }
      if (!reuseFresh ||
          workspaceAccessDenied(failure) ||
          failure is StateError) {
        _applications.clear();
        _complete = false;
        loaded = false;
      }
      error = failure is StateError
          ? failure.message.toString()
          : failure is PostgrestException && failure.code == '42501'
          ? 'An active Job Seeker account is required to view applications.'
          : 'Unable to load applications. Please retry.';
    } finally {
      if (!_disposed && generation == _generation) {
        if (source.userId != actor) {
          reset();
        } else {
          loading = false;
          notifyListeners();
        }
      }
    }
  }

  void _applySnapshot(MyApplicationSnapshot snapshot) {
    final applications = snapshot.rows.map(MyJobApplication.new).toList();
    _applications
      ..clear()
      ..addAll(applications);
    _complete = snapshot.complete;
    loaded = true;
  }

  void reset() {
    ++_generation;
    _actorId = source.userId;
    _applications.clear();
    _complete = false;
    loading = false;
    loaded = false;
    error = 'Your session changed. Refresh your applications.';
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    ++_generation;
    _subscription.cancel();
    super.dispose();
  }
}
