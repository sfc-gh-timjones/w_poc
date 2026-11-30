-- =====================================================================
-- html_emails_2/01_setup.sql — PRODUCTION email setup (one-time)
-- Run as ACCOUNTADMIN.
--
-- Requires: html_emails/01_setup.sql already run
--   (creates WKS_COMPLIANCE_EMAIL_INT and WKS_POC.REPORTING schema)
--
-- New objects created here:
--   WKS_POC.REPORTING.EMAIL_RECIPIENTS  — control table with ACTIVE_FLG
-- =====================================================================
USE ROLE ACCOUNTADMIN;
USE DATABASE WKS_POC;
USE SCHEMA REPORTING;
USE WAREHOUSE INGESTION_WH;

-- Control table: who receives the daily compliance email.
-- ACTIVE_FLG = FALSE pauses emails to a recipient without deleting them.
-- DL_EMAIL must match the "DL Email Address" column in RISK_COMPLIANCE_REPORT.
CREATE TABLE IF NOT EXISTS WKS_POC.REPORTING.EMAIL_RECIPIENTS (
  DL_EMAIL   VARCHAR(255) NOT NULL,
  ACTIVE_FLG BOOLEAN      NOT NULL DEFAULT TRUE,
  NOTES      VARCHAR(500),
  CONSTRAINT PK_EMAIL_RECIPIENTS PRIMARY KEY (DL_EMAIL)
)
COMMENT = 'Controls who receives the daily compliance email. Toggle ACTIVE_FLG to pause/resume without deleting a recipient.';

-- NOTE: email addresses must belong to a verified Snowflake user in this account.
-- Seed with real recipients (use Grace's real values here):
-- INSERT INTO WKS_POC.REPORTING.EMAIL_RECIPIENTS (DL_EMAIL, ACTIVE_FLG) VALUES
--   ('district.leader@wks.com', TRUE),
--   ('another.leader@wks.com',  TRUE);

-- Check
SELECT * FROM WKS_POC.REPORTING.EMAIL_RECIPIENTS ORDER BY ACTIVE_FLG DESC, DL_EMAIL;
