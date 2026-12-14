-- Run against an isolated database after applying the migration.
-- Exercise the installed check on temporary rows only.
BEGIN;

CREATE TEMP TABLE employment_type_probe (employment_type text NOT NULL)
    ON COMMIT DROP;

DO $test$
DECLARE
    definition text;
    rejected_constraint text;
    supported_type text;
BEGIN
    SELECT pg_catalog.pg_get_constraintdef(c.oid)
    INTO STRICT definition
    FROM pg_catalog.pg_constraint AS c
    WHERE c.conrelid = 'public.job_postings'::regclass
      AND c.conname = 'job_postings_employment_type_check'
      AND c.contype = 'c'
      AND c.convalidated;

    IF NOT EXISTS (
        SELECT 1 FROM pg_catalog.pg_attribute
        WHERE attrelid = 'public.job_postings'::regclass
          AND attname = 'employment_type'
          AND attnotnull
          AND NOT attisdropped
    ) THEN
        RAISE EXCEPTION 'job_postings.employment_type must remain NOT NULL';
    END IF;

    EXECUTE format(
        'ALTER TABLE pg_temp.employment_type_probe ADD CONSTRAINT job_postings_employment_type_check %s',
        definition
    );

    FOREACH supported_type IN ARRAY ARRAY[
        'full_time', 'part_time', 'internship', 'contract', 'temporary'
    ] LOOP
        INSERT INTO pg_temp.employment_type_probe VALUES (supported_type);
    END LOOP;

    BEGIN
        INSERT INTO pg_temp.employment_type_probe VALUES ('unknown_type');
        RAISE EXCEPTION 'The installed check accepted an unknown employment type';
    EXCEPTION WHEN check_violation THEN
        GET STACKED DIAGNOSTICS rejected_constraint = CONSTRAINT_NAME;
        IF rejected_constraint IS DISTINCT FROM 'job_postings_employment_type_check' THEN
            RAISE;
        END IF;
    END;
END;
$test$;

ROLLBACK;
