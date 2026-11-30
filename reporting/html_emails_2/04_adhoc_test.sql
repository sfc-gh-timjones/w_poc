-- =====================================================================
-- html_emails_2/04_adhoc_test.sql — ONE-TIME test: redirect all to your email
-- =====================================================================
-- This call sends the full set of compliance emails — one per active
-- recipient in EMAIL_RECIPIENTS — but redirects ALL of them to your
-- own address (TEST_RECIPIENT). You receive N emails, one per active DL,
-- each showing only that DL's district data.
--
-- This lets you verify:
--   - Every DL's district report looks correct
--   - Formatting, table, color coding, totals
--   - Number of emails matches active rows in EMAIL_RECIPIENTS
--
-- ⚠ Email addresses must belong to verified users in this Snowflake
--   account. External addresses (e.g. gmail) will fail unless a
--   Snowflake user with that email exists in the account.
--
-- =====================================================================
USE ROLE ACCOUNTADMIN;
USE DATABASE WKS_POC;
USE SCHEMA REPORTING;
USE WAREHOUSE INGESTION_WH;

-- View the active recipients and what districts they own
SELECT
  r.DL_EMAIL,
  r.ACTIVE_FLG,
  COUNT(DISTINCT rpt."District Leader & Area Filter") AS districts,
  COUNT(*)                                             AS location_rows
FROM WKS_POC.REPORTING.EMAIL_RECIPIENTS AS r
LEFT JOIN WKS_POC.TRANSFORMATIONS.RISK_COMPLIANCE_REPORT AS rpt
  ON rpt."DL Email Address" = r.DL_EMAIL
  AND rpt."Compliance Proxy Date" = (
    SELECT MAX("Compliance Proxy Date")
    FROM WKS_POC.TRANSFORMATIONS.RISK_COMPLIANCE_REPORT
    WHERE "Compliance Proxy Date" <= CURRENT_DATE()
  )
GROUP BY r.DL_EMAIL, r.ACTIVE_FLG
ORDER BY r.ACTIVE_FLG DESC, r.DL_EMAIL;

-- Send all DL emails to your own address for verification.
-- You will receive one email per active DL in EMAIL_RECIPIENTS.
CALL WKS_POC.REPORTING.SEND_COMPLIANCE_EMAIL_PRODUCTION(
  TEST_RECIPIENT => 'grace.brockwell@wksusa.com'   -- <<< replace with your email
);

-- ── TOGGLE RECIPIENTS ───────────────────────────────────────────────
-- Pause a recipient (stop their daily email):
--   UPDATE WKS_POC.REPORTING.EMAIL_RECIPIENTS
--   SET ACTIVE_FLG = FALSE WHERE DL_EMAIL = 'someone@wks.com';
--
-- Resume a recipient:
--   UPDATE WKS_POC.REPORTING.EMAIL_RECIPIENTS
--   SET ACTIVE_FLG = TRUE WHERE DL_EMAIL = 'someone@wks.com';
--
-- Add a new recipient:
--   INSERT INTO WKS_POC.REPORTING.EMAIL_RECIPIENTS (DL_EMAIL, ACTIVE_FLG)
--   VALUES ('newleader@wks.com', TRUE);
-- =====================================================================
