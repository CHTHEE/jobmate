const mediationMessagesEnabled = bool.fromEnvironment(
  'JOBMATE_DISPUTE_MEDIATION_MESSAGES',
  defaultValue: true,
);

const disputeInvalidationsTable = 'jobmate_dispute_invalidations_v1';
