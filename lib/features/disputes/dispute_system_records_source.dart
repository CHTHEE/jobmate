enum DisputeSystemSection { application, offer, attendance, closure, payment }

abstract interface class DisputeSystemRecordsSource {
  Future<Map<String, dynamic>?> systemRecords(
    String disputeId,
    DisputeSystemSection section, {
    int shiftPage = 0,
  });
}
