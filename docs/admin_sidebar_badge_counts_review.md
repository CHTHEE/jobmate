# Administrator sidebar badge counts

The Messages badge reads the existing mediation inbox unread total. The shared controller reconciles authorized messages using Realtime, read events and its existing foreground repair timer. The badge disappears when the unread total reaches zero or access is lost.

The current queue contracts do not provide the following totals across an Administrator's actionable work.

| Destination | Existing contract | Missing result |
| --- | --- | --- |
| Company Verification | The Dashboard summary counts all pending document requests. The document and logo queue RPCs page separately and exclude companies where the Administrator has a conflict. | One exact count of reviewable pending document and logo requests. |
| Job Moderation | The moderation list pages by one status and excludes conflicted jobs. | An exact total across `flagged` and `under_review` jobs. |
| User Reports | The reports list pages all statuses and prioritizes actionable reports. | An exact total of authorized `open`, `investigating` and `information_requested` reports. |
| Disputes | The grouped list returns an exact total for one filter at a time. A group can match several status filters. | One count of distinct authorized queue entries with an `open`, `investigating` or `pending_information` child, using the queue's existing group and standalone fallback rules. |

## Backend proposal for review

Add one aggregate-only read RPC after verifying the installed queue predicates. Reuse the active Administrator and effective Superadmin capability checks and the same conflict and group visibility checks as each queue. Return a nullable total per queue. An unavailable or unauthorized count is absent, while an authorized empty queue returns zero. Return no record IDs or evidence, preserve existing table grants, and restrict RPC execution to the intended authenticated callers. Compare its results to the authorized queues, including mixed-status groups, conflicts and permission revocation, before connecting it to the UI.

The client can then load this summary through the existing session cache, invalidate it after a successful queue mutation, and refresh it through one existing foreground synchronization path. An unavailable summary should leave the badges hidden. There is no migration or new client request for these totals in this change.
