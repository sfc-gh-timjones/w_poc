-- =====================================================================
-- html_emails_2/03_task.sql — ONE daily task for all DLs
-- Run as ACCOUNTADMIN after 02_email_procedure.sql.
--
-- ONE task calls SEND_COMPLIANCE_EMAIL_PRODUCTION() with no arguments
-- (production mode — sends to actual DL email addresses from the
-- EMAIL_RECIPIENTS control table).
--
-- To pause emails to a specific DL:
--   UPDATE WKS_POC.REPORTING.EMAIL_RECIPIENTS
--   SET ACTIVE_FLG = FALSE WHERE DL_EMAIL = 'someone@wks.com';
--
-- To resume:
--   UPDATE WKS_POC.REPORTING.EMAIL_RECIPIENTS
--   SET ACTIVE_FLG = TRUE WHERE DL_EMAIL = 'someone@wks.com';
--
-- To test immediately:
--   EXECUTE TASK WKS_POC.REPORTING.COMPLIANCE_EMAIL_PRODUCTION;
-- =====================================================================
USE ROLE ACCOUNTADMIN;
USE DATABASE WKS_POC;
USE SCHEMA REPORTING;
USE WAREHOUSE INGESTION_WH;

CREATE OR REPLACE TASK WKS_POC.REPORTING.COMPLIANCE_EMAIL_PRODUCTION
  WAREHOUSE = INGESTION_WH
  SCHEDULE  = 'USING CRON 0 6 * * * America/Los_Angeles'
  COMMENT   = 'Sends personalized compliance emails to all active DLs in EMAIL_RECIPIENTS'
AS
  CALL WKS_POC.REPORTING.SEND_COMPLIANCE_EMAIL_PRODUCTION();

ALTER TASK WKS_POC.REPORTING.COMPLIANCE_EMAIL_PRODUCTION RESUME;

-- Check
SHOW TASKS LIKE 'COMPLIANCE_EMAIL_PRODUCTION' IN SCHEMA WKS_POC.REPORTING;
