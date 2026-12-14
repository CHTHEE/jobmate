# Approved QA configuration

The Chat runtime harness and supervised Work Evidence flows use synthetic scope identifiers by default. Each flow continues to require the signed-in actor, matching application or assignment, the expected current record state, and the existing backend authorization. Chat writes still use the fixed message and request identity for each approved participant.

For an explicitly approved debug run, the project owner provides the test IDs privately. Create an ignored `jobmate-qa.local.json` file in the project root. Use lowercase UUIDs. Configure all three Chat values together. The assignment setting is independent.

```json
{
  "JOBMATE_QA_CHAT_APPLICATION_ID": "APPROVED_APPLICATION_UUID",
  "JOBMATE_QA_CHAT_SEEKER_ID": "APPROVED_JOB_SEEKER_UUID",
  "JOBMATE_QA_CHAT_EMPLOYER_ID": "APPROVED_EMPLOYER_UUID",
  "JOBMATE_QA_WORK_EVIDENCE_ASSIGNMENT_ID": "APPROVED_ASSIGNMENT_UUID"
}
```

Omit entries for the flow you are not running. Launch one debug target with the local file.

```sh
flutter run -d chrome --web-port=3000 --dart-define-from-file=jobmate-qa.local.json
```

Open `/#/debug/chat-acceptance` for Chat or the authorized assignment in the regular Work Evidence workspace. A partial, malformed or duplicate-ID Chat configuration prevents scoped writes. Work Evidence uses the synthetic scope in profile and release builds. Keep test IDs and any configured debug builds private. Flutter build values are embedded in the client.

Use [Chat QA guidance](chat_phase3_runtime_acceptance.md) for the historical acceptance procedure and [work evidence documentation](work_evidence_workflow.md) for the workflow. The old approvals identify specific trials. Obtain separate authorization before testing with different hosted records.
