# Phase 2F Job target integration with User Reports

Phase 2E's prepared User Reports migration currently supports `users.user_id`
and `companies.company_id` targets. Keep its RPCs and migration unchanged.
Job Posting reports should be added only after the Job Posting owner agrees to
this contract.

## Proposed integration

- A follow-up, versioned report submission RPC accepts a nullable
  `p_target_job_id`; retain the existing submission RPC signature for existing
  clients. Do not overload the current RPC with a changed argument list.
- Add a nullable foreign key to the existing `public.job_postings(job_id)`.
  In the same migration, replace the current exactly-one User/Company target
  constraint with an exactly-one-of-User/Company/Job constraint. Discover and
  validate the deployed constraint by definition before replacing it; do not
  assume a generated constraint name.
- The selector is a narrow authenticated RPC returning only the existing job
  ID, title, company name and posting state. Do not return salary, applicant,
  contact or internal moderation information. Validate eligibility and target
  existence again in the submission RPC.
- Extend Admin conflict-of-interest checks to exclude reports about a job
  created by the Admin, a company created by the Admin, or a company the Admin
  belongs to. Preserve the existing User and Company conflict checks.
- Keep the target from reading the report and do not notify the reported
  employer. Existing reporter privacy, status history, and reviewer
  notifications remain unchanged.
- Job Moderation remains a separate workflow. Filing or resolving a report
  must not flag, restrict, close, or otherwise update the job.

## Dependencies and release gate

Phase 2E does not depend on Phase 2F, Disputes, or this contract. The Job
Moderation migration can be prepared after Phase 2B and Phase 2D. Applying the
Job target extension additionally requires the existing Job Posting schema,
agreement on eligible job states and report categories, and integration review
by the Job Posting/Application owner. No live database was changed.
