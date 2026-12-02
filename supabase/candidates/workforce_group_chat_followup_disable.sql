-- Leaves historical attachment reads and cleanup available.
BEGIN;
SET LOCAL lock_timeout = '5s';
DO $review$
BEGIN
 IF current_user <> 'postgres' OR
   current_setting('jobmate.workforce_chat_followup_disable_reviewed',true) IS DISTINCT FROM 'yes' THEN
   RAISE EXCEPTION 'Workforce follow-up containment requires database-owner review.';
 END IF;
END;
$review$;
UPDATE workforce_chat_private.attachment_release SET enabled=false WHERE singleton;
ALTER TABLE public.workforce_chat_members DISABLE TRIGGER workforce_chat_worker_invitation;
COMMIT;
