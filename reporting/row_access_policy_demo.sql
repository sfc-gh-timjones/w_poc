-- =====================================================================
-- row_access_policy_demo.sql
-- Self-contained demo of Snowflake Row Access Policies (RAP).
--
-- This script uses SYNTHETIC data to show how the same table can
-- return different row counts depending on the caller's role:
--
--   ACCOUNTADMIN   → 1,000 rows  (all data)
--   SYSADMIN       →   500 rows  (North + South regions only)
--   RAP_DEMO_INTERN→   250 rows  (North region only)
--   any other role →     0 rows  (default deny)
--
-- Run this entire script as ACCOUNTADMIN.
-- =====================================================================

USE ROLE ACCOUNTADMIN;
USE DATABASE WKS_POC;
USE SCHEMA REPORTING;
USE WAREHOUSE INGESTION_WH;

-- =====================================================================
-- SECTION 1 — SYNTHETIC DATA (1,000 deterministic rows)
-- =====================================================================

-- Drop & recreate so the script is idempotent
CREATE OR REPLACE TABLE WKS_POC.REPORTING.RAP_DEMO_LOCATIONS (
    record_id        INTEGER,
    region           VARCHAR(10),   -- North / South / East / West (250 each)
    district         VARCHAR(20),   -- District 01 – District 10 (100 each)
    location_name    VARCHAR(40),
    manager_email    VARCHAR(60),
    compliance_score NUMBER(5,2),   -- 50.00 – 99.00
    inspection_date  DATE
);

INSERT INTO WKS_POC.REPORTING.RAP_DEMO_LOCATIONS
SELECT
    -- row number 1-1000
    ROW_NUMBER() OVER (ORDER BY SEQ4())                                    AS record_id,

    -- 4 regions, 250 rows each (deterministic via MOD on row number)
    CASE MOD(ROW_NUMBER() OVER (ORDER BY SEQ4()) - 1, 4)
        WHEN 0 THEN 'North'
        WHEN 1 THEN 'South'
        WHEN 2 THEN 'East'
        ELSE        'West'
    END                                                                     AS region,

    -- 10 districts, 100 rows each
    'District ' || LPAD(
        (MOD(ROW_NUMBER() OVER (ORDER BY SEQ4()) - 1, 10) + 1)::VARCHAR, 2, '0'
    )                                                                       AS district,

    -- location names like "Location 0001"
    'Location ' || LPAD(ROW_NUMBER() OVER (ORDER BY SEQ4())::VARCHAR, 4, '0')
                                                                            AS location_name,

    -- manager emails keyed to district so the same district always has the same DL
    'dl.' || LOWER(REPLACE(
        'District ' || LPAD(
            (MOD(ROW_NUMBER() OVER (ORDER BY SEQ4()) - 1, 10) + 1)::VARCHAR, 2, '0'
        ), ' ', '_'
    )) || '@wksusa.com'                                                     AS manager_email,

    -- compliance score 50.00 – 99.00 (cycles predictably)
    50 + MOD(ROW_NUMBER() OVER (ORDER BY SEQ4()) - 1, 50)                  AS compliance_score,

    -- inspection dates spread across the past 12 months (1 date per ~31 rows)
    DATEADD('day',
        -1 * MOD(ROW_NUMBER() OVER (ORDER BY SEQ4()) - 1, 365),
        CURRENT_DATE()
    )                                                                       AS inspection_date

FROM TABLE(GENERATOR(ROWCOUNT => 1000));

-- Quick sanity check — expect 1000 rows, 250 per region
SELECT region, COUNT(*) AS row_count
FROM WKS_POC.REPORTING.RAP_DEMO_LOCATIONS
GROUP BY region
ORDER BY region;

-- =====================================================================
-- SECTION 2 — ROW ACCESS POLICY
--
-- Policy predicate logic (evaluated per row, per query):
--
--   CURRENT_ROLE() returns the primary active role only. Use this when
--   you want strict per-role filtering unaffected by secondary roles.
--
--   IS_ROLE_IN_SESSION() would also match inherited roles in the session
--   hierarchy — use that when you want role inheritance to flow through
--   (e.g. a custom role that inherits SYSADMIN should also see its rows).
--
--   For the real WKS use case, the predicate would instead be:
--     CURRENT_USER_EMAIL() = p_dl_email
--   so each DL email only sees their own locations.
-- =====================================================================

CREATE OR REPLACE ROW ACCESS POLICY WKS_POC.REPORTING.RAP_DEMO_REGION_POLICY
    AS (p_region VARCHAR) RETURNS BOOLEAN ->
    CASE
        -- Full access: ACCOUNTADMIN sees every row
        WHEN CURRENT_ROLE() = 'ACCOUNTADMIN'    THEN TRUE

        -- Partial access: SYSADMIN sees North + South (500 rows)
        WHEN CURRENT_ROLE() = 'SYSADMIN'        THEN p_region IN ('North', 'South')

        -- Restricted access: intern role sees North only (250 rows)
        WHEN CURRENT_ROLE() = 'RAP_DEMO_INTERN' THEN p_region = 'North'

        -- Default deny: all other roles see nothing
        ELSE FALSE
    END;

-- Attach the policy to the table, keyed on the REGION column
ALTER TABLE WKS_POC.REPORTING.RAP_DEMO_LOCATIONS
    ADD ROW ACCESS POLICY WKS_POC.REPORTING.RAP_DEMO_REGION_POLICY
    ON (region);

-- =====================================================================
-- SECTION 3 — CREATE DEMO ROLE & GRANT ACCESS
-- =====================================================================

-- Create a lightweight intern role for the demo
CREATE ROLE IF NOT EXISTS RAP_DEMO_INTERN;

-- Grant the intern role SELECT on the table (the RAP will still filter rows)
GRANT USAGE  ON DATABASE WKS_POC                              TO ROLE RAP_DEMO_INTERN;
GRANT USAGE  ON SCHEMA   WKS_POC.REPORTING                   TO ROLE RAP_DEMO_INTERN;
GRANT SELECT ON TABLE    WKS_POC.REPORTING.RAP_DEMO_LOCATIONS TO ROLE RAP_DEMO_INTERN;
GRANT USAGE  ON WAREHOUSE INGESTION_WH                        TO ROLE RAP_DEMO_INTERN;

-- Make the intern role available to ACCOUNTADMIN for USE ROLE switching
GRANT ROLE RAP_DEMO_INTERN TO ROLE ACCOUNTADMIN;

-- =====================================================================
-- SECTION 4 — VERIFY: SAME QUERY, DIFFERENT RESULTS BY ROLE
--
-- Run each block separately and observe the row count drop.
-- =====================================================================

-- ── As ACCOUNTADMIN: expects 1,000 rows ──────────────────────────────
USE ROLE ACCOUNTADMIN;

SELECT 'ACCOUNTADMIN' AS current_role, region, COUNT(*) AS row_count
FROM WKS_POC.REPORTING.RAP_DEMO_LOCATIONS
GROUP BY region
ORDER BY region;
-- Expected: North 250 | South 250 | East 250 | West 250 → total 1,000


-- ── As SYSADMIN: expects 500 rows (North + South only) ───────────────
USE ROLE SYSADMIN;

SELECT 'SYSADMIN' AS current_role, region, COUNT(*) AS row_count
FROM WKS_POC.REPORTING.RAP_DEMO_LOCATIONS
GROUP BY region
ORDER BY region;
-- Expected: North 250 | South 250 → total 500 (East and West hidden)


-- ── As RAP_DEMO_INTERN: expects 250 rows (North only) ────────────────
USE ROLE RAP_DEMO_INTERN;

SELECT 'RAP_DEMO_INTERN' AS current_role, region, COUNT(*) AS row_count
FROM WKS_POC.REPORTING.RAP_DEMO_LOCATIONS
GROUP BY region
ORDER BY region;
-- Expected: North 250 → total 250

-- Full row view (intern only sees their 250 rows)
SELECT * FROM WKS_POC.REPORTING.RAP_DEMO_LOCATIONS LIMIT 10;


-- ── Confirm policy is attached ────────────────────────────────────────
USE ROLE ACCOUNTADMIN;

SELECT policy_name, ref_entity_name, ref_column_names
FROM TABLE(
    INFORMATION_SCHEMA.POLICY_REFERENCES(
        policy_name => 'WKS_POC.REPORTING.RAP_DEMO_REGION_POLICY'
    )
);

-- =====================================================================
-- SECTION 5 — CLEANUP (run when demo is done)
-- =====================================================================

-- USE ROLE ACCOUNTADMIN;
-- ALTER TABLE WKS_POC.REPORTING.RAP_DEMO_LOCATIONS
--     DROP ROW ACCESS POLICY WKS_POC.REPORTING.RAP_DEMO_REGION_POLICY;
-- DROP TABLE  IF EXISTS WKS_POC.REPORTING.RAP_DEMO_LOCATIONS;
-- DROP ROW ACCESS POLICY IF EXISTS WKS_POC.REPORTING.RAP_DEMO_REGION_POLICY;
-- DROP ROLE   IF EXISTS RAP_DEMO_INTERN;
