BEGIN;

SET LOCAL lock_timeout = '5s';

ALTER TABLE public.job_postings
    DROP CONSTRAINT job_postings_employment_type_check,
    ADD CONSTRAINT job_postings_employment_type_check
        CHECK (employment_type IN (
            'full_time',
            'part_time',
            'internship',
            'contract',
            'temporary'
        ));

COMMIT;
