-- READ ONLY. Run only after the V2 shadow candidate and postflight.
-- Aggregate output contains no Company identifiers, names, evidence identifiers,
-- assessment reasons, Administrator identities, or Dispute details.
WITH calculated AS (
  SELECT private.calculate_company_internal_trust_v1(c.company_id) AS v1,
    private.calculate_company_internal_trust_v2(c.company_id) AS v2
  FROM public.companies c
), classified AS (
  SELECT v1->>'state' AS v1_state,v2->>'state' AS v2_state,
    (v1->>'trust_score')::numeric AS v1_score,
    (v2->>'trust_score')::numeric AS v2_score,
    (v2#>>'{factor_scores,moderation,population_count}')::bigint AS moderation_population,
    (v2#>>'{factor_scores,moderation,terminal_reviewed_count}')::bigint AS terminal_reviews,
    (v2#>>'{factor_scores,moderation,coverage_percent}')::numeric AS moderation_coverage,
    (v2#>>'{factor_scores,dispute,matured_engagement_count}')::bigint AS matured_engagements,
    (v2#>>'{factor_scores,dispute,fault_affected_engagement_count}')::bigint AS fault_engagements,
    (v2#>>'{factor_scores,dispute,pending_count}')::bigint AS pending_disputes,
    (v2#>>'{factor_scores,dispute,unattributable_count}')::bigint AS unattributable_disputes
  FROM calculated
), summary AS (
  SELECT v1_state,v2_state,
    CASE WHEN v1_score IS NULL THEN 'unavailable'
      WHEN v1_score<50 THEN 'below_50' ELSE 'at_least_50' END AS v1_band,
    CASE WHEN v2_score IS NULL THEN 'unavailable'
      WHEN v2_score<50 THEN 'below_50' ELSE 'at_least_50' END AS v2_band,
    pg_catalog.count(*) AS company_count,
    pg_catalog.min(v2_score-v1_score) AS minimum_score_delta,
    pg_catalog.max(v2_score-v1_score) AS maximum_score_delta,
    pg_catalog.min(moderation_population) AS minimum_moderation_population,
    pg_catalog.max(moderation_population) AS maximum_moderation_population,
    pg_catalog.min(terminal_reviews) AS minimum_terminal_reviews,
    pg_catalog.max(terminal_reviews) AS maximum_terminal_reviews,
    pg_catalog.min(moderation_coverage) AS minimum_moderation_coverage,
    pg_catalog.max(moderation_coverage) AS maximum_moderation_coverage,
    pg_catalog.min(matured_engagements) AS minimum_matured_engagements,
    pg_catalog.max(matured_engagements) AS maximum_matured_engagements,
    pg_catalog.sum(fault_engagements) AS fault_affected_engagements,
    pg_catalog.sum(pending_disputes) AS pending_dispute_incidents,
    pg_catalog.sum(unattributable_disputes) AS unattributable_dispute_incidents
  FROM classified GROUP BY v1_state,v2_state,v1_band,v2_band
)
SELECT * FROM summary ORDER BY v1_state,v2_state,v1_band,v2_band;
