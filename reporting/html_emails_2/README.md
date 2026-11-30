# Production Compliance Emails (html_emails_2)

Sends a personalized daily compliance email to every active district leader — one email per DL, showing only their district's data. One task, one procedure, driven by a simple control table.

## How it differs from html_emails/ (the demo)

| | `html_emails/` | `html_emails_2/` (this folder) |
|---|---|---|
| Tasks | 3 (one per hardcoded district) | 1 |
| Recipients | Hardcoded in task SQL | `EMAIL_RECIPIENTS` control table |
| Toggle on/off | Edit the task | Flip `ACTIVE_FLG` in one row |
| Test mode | Edit the task | Pass `TEST_RECIPIENT` to proc |
| Filter | Hardcoded district string | Loops all active DL Email Addresses |

## Run in this order

| Step | File | What it does |
|---|---|---|
| 1 | `01_setup.sql` | Creates `EMAIL_RECIPIENTS` control table (schema + integration must exist from `../html_emails/01_setup.sql`) |
| 2 | `02_email_procedure.sql` | Creates `SEND_COMPLIANCE_EMAIL_PRODUCTION(TEST_RECIPIENT DEFAULT NULL)` |
| 3 | `03_task.sql` | Creates and resumes one daily task at 6 AM Pacific |
| — | `04_adhoc_test.sql` | One-time test: redirects all emails to your address |

## Recipient management (EMAIL_RECIPIENTS table)

```sql
-- View current recipients
SELECT * FROM WKS_POC.REPORTING.EMAIL_RECIPIENTS ORDER BY ACTIVE_FLG DESC, DL_EMAIL;

-- Add a recipient
INSERT INTO WKS_POC.REPORTING.EMAIL_RECIPIENTS (DL_EMAIL, ACTIVE_FLG)
VALUES ('leader@wks.com', TRUE);

-- Pause a recipient (keeps them in the table, just stops emails)
UPDATE WKS_POC.REPORTING.EMAIL_RECIPIENTS SET ACTIVE_FLG = FALSE WHERE DL_EMAIL = 'leader@wks.com';

-- Resume
UPDATE WKS_POC.REPORTING.EMAIL_RECIPIENTS SET ACTIVE_FLG = TRUE WHERE DL_EMAIL = 'leader@wks.com';
```

The DL_EMAIL in this table must match the `"DL Email Address"` column in `RISK_COMPLIANCE_REPORT` (which comes from the location master). If a DL's email changes in the location master, update it here too.

## Testing

Run `04_adhoc_test.sql` and pass your email as `TEST_RECIPIENT`. You will receive one email per active row in `EMAIL_RECIPIENTS`, each showing only that DL's district data:

```sql
CALL WKS_POC.REPORTING.SEND_COMPLIANCE_EMAIL_PRODUCTION(
  TEST_RECIPIENT => 'your.email@wks.com'
);
```

The procedure returns a summary line: `Period: November 2026 | Sent: 2 | Errors: 0`

## Email address requirement

Recipients must be verified Snowflake account users (or be listed in `ALLOWED_RECIPIENTS` on the notification integration). An external email like `name@gmail.com` will fail unless a Snowflake user with that address exists in the account. The procedure handles individual send failures gracefully — one bad address does not block the others.

## Monitoring

```sql
SELECT NAME, STATE, ERROR_MESSAGE, SCHEDULED_TIME, COMPLETED_TIME
FROM TABLE(INFORMATION_SCHEMA.TASK_HISTORY(
  TASK_NAME => 'COMPLIANCE_EMAIL_PRODUCTION',
  SCHEDULED_TIME_RANGE_START => DATEADD('day', -7, CURRENT_TIMESTAMP())
))
WHERE DATABASE_NAME = 'WKS_POC' AND SCHEMA_NAME = 'REPORTING'
ORDER BY SCHEDULED_TIME DESC;
```

## Notes

- Runs daily at 6 AM Pacific on `INGESTION_WH` (1 hour after the 4 AM SBN ingest).
- The proc reads whatever `ACTIVE_FLG = TRUE` rows exist at run time — changes take effect immediately without touching the task.
- `WKS_POC` is hardcoded throughout. Find-replace if the database name changes.
- DL email matching: `"DL Email Address" = dl_email` (exact match). If a DL's location master email changes, update `EMAIL_RECIPIENTS` to match.
