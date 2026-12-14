-- Run only after disabling search and confirming these objects belong to
-- 20261118000100_workplace_place_search_quota.sql.
-- Drops only the quota objects and their reservation history. No CASCADE.
BEGIN;

DROP FUNCTION IF EXISTS public.reserve_workplace_place_search(uuid);
DROP TABLE IF EXISTS workplace_search_private.reservations;
DROP SCHEMA IF EXISTS workplace_search_private;

COMMIT;
