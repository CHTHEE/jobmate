-- READ ONLY. Pure V2 policy examples; no catalog or business-row access.
-- These verify arithmetic/state rules only, not the installed evidence adapter.
WITH examples(scenario,verified,population,terminal,cleared,matured,faulted,
  coverage_complete,pending,unattributable,expected_state,expected_score) AS (
  VALUES
    ('Complete evidence, no disputes',true,5,4,4,3,0,true,0,0,'available',100.00::numeric),
    ('Exactly 80 percent moderation coverage',true,5,4,3,4,1,true,0,0,'available',75.00),
    ('Insufficient moderation coverage',true,5,3,3,3,0,true,0,0,'moderation_coverage_incomplete',NULL),
    ('Insufficient matured engagements',true,1,1,1,2,0,true,0,0,'insufficient_matured_engagements',NULL),
    ('Employer fault affects one engagement',true,1,1,1,4,1,true,0,0,'available',87.50),
    ('Both at fault affects one engagement',true,1,1,1,3,1,true,0,0,'available',83.34),
    ('Duplicate incidents still affect one engagement',true,1,1,1,3,1,true,0,0,'available',83.34),
    ('Unresolved incident',true,1,1,1,3,0,false,1,0,'dispute_evidence_unresolved',NULL),
    ('Pending appeal',true,1,1,1,3,1,false,1,0,'dispute_evidence_unresolved',NULL),
    ('Unsafe engagement attribution',true,1,1,1,3,0,false,0,1,'dispute_evidence_unresolved',NULL),
    ('Coverage not attested',true,1,1,1,3,0,false,0,0,'dispute_coverage_incomplete',NULL),
    ('Company verification required',false,1,1,1,3,0,true,0,0,'verification_required',NULL)
), calculated AS (
  SELECT e.*,
    CASE WHEN terminal>=1 AND population>0
      AND 100::numeric*terminal/population>=80
      THEN pg_catalog.round(100::numeric*cleared/terminal,2) END AS m,
    CASE WHEN matured>=3 AND coverage_complete AND pending=0 AND unattributable=0
      THEN pg_catalog.round(100::numeric*(matured-faulted)/matured,2) END AS d,
    CASE WHEN NOT verified THEN 'verification_required'
      WHEN terminal<1 THEN 'insufficient_moderation_evidence'
      WHEN population=0 OR 100::numeric*terminal/population<80
        THEN 'moderation_coverage_incomplete'
      WHEN matured<3 THEN 'insufficient_matured_engagements'
      WHEN pending>0 OR unattributable>0 THEN 'dispute_evidence_unresolved'
      WHEN NOT coverage_complete THEN 'dispute_coverage_incomplete'
      ELSE 'available' END AS actual_state
  FROM examples e
), results AS (
  SELECT scenario,expected_state,actual_state,expected_score,m,d,
    CASE WHEN actual_state='available'
      THEN pg_catalog.round(0.50*m+0.50*d,2) END AS actual_score
  FROM calculated
), eligibility(score,expected_eligible) AS (
  VALUES (49.99::numeric,false),(50.00::numeric,true),(50.01::numeric,true)
)
SELECT 'formula' AS check_type,scenario,
  CASE WHEN actual_state=expected_state
    AND actual_score IS NOT DISTINCT FROM expected_score THEN 'PASS' ELSE 'FAIL' END AS state,
  pg_catalog.jsonb_build_object('expected_state',expected_state,'actual_state',actual_state,
    'M',m,'D',d,'expected_score',expected_score,'actual_score',actual_score)::text AS details
FROM results
UNION ALL
SELECT 'eligibility_boundary','Score '||score::text,
  CASE WHEN (score>=50)=expected_eligible THEN 'PASS' ELSE 'FAIL' END,
  pg_catalog.jsonb_build_object('score',score,'eligible',score>=50)::text
FROM eligibility
ORDER BY check_type,scenario;
