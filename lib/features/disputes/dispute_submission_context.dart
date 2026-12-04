class DisputeSubmissionContext {
  const DisputeSubmissionContext({
    required this.category,
    required this.relatedId,
    required this.jobTitle,
    this.companyName,
    this.workerName,
    this.recordLabel,
  }) : assert(category == 'recruitment' || category == 'work');

  final String category;
  final String relatedId;
  final String jobTitle;
  final String? companyName, workerName, recordLabel;
}

/// An application conversation has exactly one Application. Shift choices are
/// loaded from an authorized reader scoped to that same Application.
class ApplicationDisputeScope {
  const ApplicationDisputeScope({
    required this.application,
    required this.isCurrent,
    required this.listShifts,
  });

  final DisputeSubmissionContext application;
  final bool Function() isCurrent;
  final Future<List<Map<String, dynamic>>> Function({
    required int limit,
    required int offset,
  })
  listShifts;
}
