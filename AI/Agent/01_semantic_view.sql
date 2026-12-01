-- =====================================================================
-- AI/Agent/01_semantic_view.sql — WKS Compliance Semantic View
-- Run as ACCOUNTADMIN after all TRANSFORMATIONS scripts are complete.
--
-- Creates: WKS_POC.REPORTING.WKS_COMPLIANCE_ANALYST
--
-- ⚠️  CREATE OR REPLACE drops ALL grants on the semantic view.
--     After running this script, re-run the grants below (or from scripts
--     03/04) to restore WKS_MCP_ACCESS and SYSADMIN access.
--
-- Provides Cortex Analyst with a business vocabulary for natural language
-- queries over RISK_COMPLIANCE_REPORT. Defines:
--   - 11 dimensions  (period, location, district, brand, state, etc.)
--   - 8 metrics      (completion rates per form, chargeback, overall %)
--   - AI_SQL_GENERATION instructions for period handling
--   - 3 verified queries (gold-SQL for most common questions)
-- =====================================================================
USE ROLE ACCOUNTADMIN;
USE DATABASE WKS_POC;
USE SCHEMA REPORTING;
USE WAREHOUSE INGESTION_WH;

CREATE OR REPLACE SEMANTIC VIEW WKS_POC.REPORTING.WKS_COMPLIANCE_ANALYST

  TABLES (
    compliance_report AS WKS_POC.TRANSFORMATIONS.RISK_COMPLIANCE_REPORT
  )

  FACTS (
    compliance_report.chargeback_amount
      AS "Chargeback"
      COMMENT = 'Raw chargeback amount in dollars for this location and period. Aggregate with SUM() to get totals by district or brand.',

    compliance_report.employee_obs_encoded
      AS "Monthly Employee Safety Behavior Observation Form Encoded"
      COMMENT = '1 = Completed, 0 = Missing. Use AVG() * 100 for completion rate.',

    compliance_report.safety_meeting_encoded
      AS "Monthly Safety Committee Meeting Form Encoded"
      COMMENT = '1 = Completed, 0 = Missing. Use AVG() * 100 for completion rate.',

    compliance_report.store_inspection_encoded
      AS "Monthly Store Inspection Form Encoded"
      COMMENT = '1 = Completed, 0 = Missing. Use AVG() * 100 for completion rate.',

    compliance_report.wks_plus_encoded
      AS "WKS+ Completion Encoded"
      COMMENT = '1 = Completed, 0 = Missing. Use AVG() * 100 for WKS+ completion rate.'
  )

  DIMENSIONS (
    compliance_report.compliance_period
      AS "Compliance Proxy Date"
      COMMENT = 'The compliance reporting period (always the 1st of the month). The most recent COMPLETED period is the latest date BEFORE the current calendar month: DATE_TRUNC(''MONTH'', CURRENT_DATE()). Do NOT use the current month — forms are still being submitted.',

    compliance_report.location_name
      AS "LocationDesc"
      COMMENT = 'Restaurant location name, e.g. Denny''s #3191 - Riverside.',

    compliance_report.district
      AS "District Leader & Area Filter"
      COMMENT = 'District and area label, e.g. District 1 | Area 1. Each District Leader manages multiple locations.',

    compliance_report.brand
      AS "FranchisorAbbr"
      COMMENT = 'Restaurant brand: DEN=Denny''s, EPL=El Pollo Loco, KK=Krispy Kreme, WEN=Wendy''s.'
      SAMPLE_VALUES ('DEN', 'EPL', 'KK', 'WEN')
      IS_ENUM,

    compliance_report.region_leader
      AS "RegionLeaderName"
      COMMENT = 'Name of the Regional Leader responsible for the district.',

    compliance_report.state
      AS "St"
      COMMENT = 'US state abbreviation where the location operates, e.g. CA, CO.',

    compliance_report.dl_email
      AS "DL Email Address"
      COMMENT = 'Email address of the District Leader responsible for this location.',

    compliance_report.employee_obs_status
      AS "Monthly Employee Safety Behavior Observation Form Completion"
      COMMENT = 'Whether the Monthly Employee Safety Behavior Observation Form was completed. Values: Completed or Missing.'
      SAMPLE_VALUES ('Completed', 'Missing')
      IS_ENUM,

    compliance_report.safety_meeting_status
      AS "Monthly Safety Committee Meeting Form Completion"
      COMMENT = 'Whether the Monthly Safety Committee Meeting Form was completed. Values: Completed or Missing.'
      SAMPLE_VALUES ('Completed', 'Missing')
      IS_ENUM,

    compliance_report.store_inspection_status
      AS "Monthly Store Inspection Form Completion"
      COMMENT = 'Whether the Monthly Store Inspection Form was completed. Values: Completed or Missing.'
      SAMPLE_VALUES ('Completed', 'Missing')
      IS_ENUM,

    compliance_report.wks_plus_status
      AS "WKS+ Completion Status"
      COMMENT = 'WKS+ program completion status. Values: Completed or Missing. NULL means not applicable.'
      SAMPLE_VALUES ('Completed', 'Missing')
      IS_ENUM
  )

  METRICS (
    compliance_report.total_locations
      AS COUNT(*)
      COMMENT = 'Total number of location-period rows.',

    compliance_report.total_chargeback
      AS SUM(compliance_report.chargeback_amount)
      COMMENT = 'Total chargeback in dollars. Locations with incomplete forms are charged back.',

    compliance_report.avg_chargeback_per_location
      AS AVG(compliance_report.chargeback_amount)
      COMMENT = 'Average chargeback amount per location.',

    compliance_report.employee_obs_completion_rate
      AS AVG(compliance_report.employee_obs_encoded) * 100
      COMMENT = 'Percentage of locations that completed the Employee Observation form (0-100).',

    compliance_report.safety_meeting_completion_rate
      AS AVG(compliance_report.safety_meeting_encoded) * 100
      COMMENT = 'Percentage of locations that completed the Safety Committee Meeting form (0-100).',

    compliance_report.store_inspection_completion_rate
      AS AVG(compliance_report.store_inspection_encoded) * 100
      COMMENT = 'Percentage of locations that completed the Store Inspection form (0-100).',

    compliance_report.wks_plus_completion_rate
      AS AVG(compliance_report.wks_plus_encoded) * 100
      COMMENT = 'WKS+ program completion rate as a percentage (0-100).',

    compliance_report.overall_compliance_rate
      AS AVG((compliance_report.employee_obs_encoded
              + compliance_report.safety_meeting_encoded
              + compliance_report.store_inspection_encoded) / 3.0) * 100
      COMMENT = 'Overall compliance rate across all three required safety forms (0-100).'
  )

  COMMENT = 'WKS safety compliance — monthly form completion, chargeback, and WKS+ rates by location, district, brand, and state.'

  AI_SQL_GENERATION 'When asked about "this month", "the latest period", "current period", or "this period", filter Compliance Proxy Date to the most recent COMPLETED month: MAX("Compliance Proxy Date") WHERE "Compliance Proxy Date" < DATE_TRUNC(''MONTH'', CURRENT_DATE()). Do NOT include the current calendar month — forms are still being submitted and the data will be incomplete. Format chargeback as dollar amounts (e.g. $562.50). Format completion rates as percentages (e.g. 87%).'

  AI_VERIFIED_QUERIES (
    missing_locations_this_month AS (
      QUESTION 'Which locations are missing safety forms this month?'
      VERIFIED_AT 1764556800
      ONBOARDING_QUESTION TRUE
      VERIFIED_BY '(STEWARD = wks_data_team)'
      SQL 'SELECT "LocationDesc" AS location, "District Leader & Area Filter" AS district, "Monthly Employee Safety Behavior Observation Form Completion" AS emp_obs, "Monthly Safety Committee Meeting Form Completion" AS safety_mtg, "Monthly Store Inspection Form Completion" AS store_insp, "Chargeback" AS chargeback FROM WKS_POC.TRANSFORMATIONS.RISK_COMPLIANCE_REPORT WHERE "Compliance Proxy Date" = (SELECT MAX("Compliance Proxy Date") FROM WKS_POC.TRANSFORMATIONS.RISK_COMPLIANCE_REPORT WHERE "Compliance Proxy Date" < DATE_TRUNC(''MONTH'', CURRENT_DATE())) AND ("Monthly Employee Safety Behavior Observation Form Encoded" = 0 OR "Monthly Safety Committee Meeting Form Encoded" = 0 OR "Monthly Store Inspection Form Encoded" = 0) ORDER BY "District Leader & Area Filter", "LocationDesc"'
    ),
    chargeback_by_district AS (
      QUESTION 'What is the total chargeback by district this period?'
      VERIFIED_AT 1764556800
      ONBOARDING_QUESTION TRUE
      VERIFIED_BY '(STEWARD = wks_data_team)'
      SQL 'SELECT "District Leader & Area Filter" AS district, COUNT(*) AS total_locations, AVG(("Monthly Employee Safety Behavior Observation Form Encoded" + "Monthly Safety Committee Meeting Form Encoded" + "Monthly Store Inspection Form Encoded") / 3.0) * 100 AS overall_compliance_pct, SUM("Chargeback") AS total_chargeback FROM WKS_POC.TRANSFORMATIONS.RISK_COMPLIANCE_REPORT WHERE "Compliance Proxy Date" = (SELECT MAX("Compliance Proxy Date") FROM WKS_POC.TRANSFORMATIONS.RISK_COMPLIANCE_REPORT WHERE "Compliance Proxy Date" < DATE_TRUNC(''MONTH'', CURRENT_DATE())) GROUP BY "District Leader & Area Filter" ORDER BY total_chargeback DESC'
    ),
    compliance_by_brand AS (
      QUESTION 'What is the compliance rate by brand?'
      VERIFIED_AT 1764556800
      ONBOARDING_QUESTION FALSE
      VERIFIED_BY '(STEWARD = wks_data_team)'
      SQL 'SELECT "FranchisorAbbr" AS brand, COUNT(*) AS locations, AVG("Monthly Employee Safety Behavior Observation Form Encoded") * 100 AS emp_obs_pct, AVG("Monthly Safety Committee Meeting Form Encoded") * 100 AS safety_mtg_pct, AVG("Monthly Store Inspection Form Encoded") * 100 AS store_insp_pct, SUM("Chargeback") AS total_chargeback FROM WKS_POC.TRANSFORMATIONS.RISK_COMPLIANCE_REPORT WHERE "Compliance Proxy Date" = (SELECT MAX("Compliance Proxy Date") FROM WKS_POC.TRANSFORMATIONS.RISK_COMPLIANCE_REPORT WHERE "Compliance Proxy Date" < DATE_TRUNC(''MONTH'', CURRENT_DATE())) GROUP BY "FranchisorAbbr" ORDER BY total_chargeback DESC'
    )
  );

-- =====================================================================
-- SECTION 2 — RESTORE GRANTS
-- =====================================================================
-- CREATE OR REPLACE above drops all grants. Re-grant immediately so the
-- agent and MCP roles can query the semantic view without re-running
-- scripts 03 and 04. These are safe to run repeatedly.

GRANT SELECT ON SEMANTIC VIEW WKS_POC.REPORTING.WKS_COMPLIANCE_ANALYST TO ROLE SYSADMIN;
-- WKS_MCP_ACCESS is created by scripts 03/04; this grant is a no-op if
-- those haven't been run yet — run script 03 or 04 to create the role first.
GRANT SELECT ON SEMANTIC VIEW WKS_POC.REPORTING.WKS_COMPLIANCE_ANALYST TO ROLE WKS_MCP_ACCESS;

-- Verify
DESCRIBE SEMANTIC VIEW WKS_POC.REPORTING.WKS_COMPLIANCE_ANALYST;
