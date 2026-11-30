-- =====================================================================
-- html_emails_2/02_email_procedure.sql — PRODUCTION email procedure
-- Run as ACCOUNTADMIN after 01_setup.sql.
--
-- Creates: WKS_POC.REPORTING.SEND_COMPLIANCE_EMAIL_PRODUCTION
--
-- How it works:
--   1. Finds the most recent past compliance period (<= today).
--   2. Reads WKS_POC.REPORTING.EMAIL_RECIPIENTS where ACTIVE_FLG = TRUE.
--   3. For each active DL email, queries RISK_COMPLIANCE_REPORT filtered
--      to that email's rows and sends a personalized HTML email.
--   4. Returns a summary of what was sent and any errors.
--
-- TEST_RECIPIENT (optional): pass any email to redirect ALL sends to
--   that one address. Useful for testing before going live. Each DL's
--   email is still processed individually — you just receive all of them.
--
-- ACTIVE_FLG in EMAIL_RECIPIENTS: set to FALSE to pause emails to a
--   specific DL without removing them from the table.
--
-- To test:
--   CALL WKS_POC.REPORTING.SEND_COMPLIANCE_EMAIL_PRODUCTION(
--     TEST_RECIPIENT => 'grace.brockwell@wksusa.com'
--   );
--
-- To run in production mode:
--   CALL WKS_POC.REPORTING.SEND_COMPLIANCE_EMAIL_PRODUCTION();
-- =====================================================================
USE ROLE ACCOUNTADMIN;
USE DATABASE WKS_POC;
USE SCHEMA REPORTING;
USE WAREHOUSE INGESTION_WH;

CREATE OR REPLACE PROCEDURE WKS_POC.REPORTING.SEND_COMPLIANCE_EMAIL_PRODUCTION(
  TEST_RECIPIENT  VARCHAR DEFAULT NULL
)
  RETURNS VARCHAR
  LANGUAGE PYTHON
  RUNTIME_VERSION = '3.12'
  PACKAGES       = ('snowflake-snowpark-python', 'pandas', 'pyarrow')
  HANDLER        = 'run'
AS
$$
def run(session, test_recipient) -> str:
    # -----------------------------------------------------------------
    # 1. Most recent completed compliance period (<= today)
    # -----------------------------------------------------------------
    latest_row = session.sql("""
        SELECT MAX("Compliance Proxy Date") AS cp
        FROM WKS_POC.TRANSFORMATIONS.RISK_COMPLIANCE_REPORT
        WHERE "Compliance Proxy Date" <= CURRENT_DATE()
    """).collect()
    latest = latest_row[0]["CP"]
    if latest is None:
        return "No past compliance periods found -- no emails sent."
    month_label = latest.strftime("%B %Y")

    # -----------------------------------------------------------------
    # 2. Read active recipients from the control table
    # -----------------------------------------------------------------
    recipients_df = session.sql("""
        SELECT DL_EMAIL
        FROM WKS_POC.REPORTING.EMAIL_RECIPIENTS
        WHERE ACTIVE_FLG = TRUE
        ORDER BY DL_EMAIL
    """).to_pandas()
    recipients_df.columns = [c.lower() for c in recipients_df.columns]

    if recipients_df.empty:
        return f"No active recipients in EMAIL_RECIPIENTS -- no emails sent."

    test_mode = test_recipient is not None and str(test_recipient).strip() != ""
    sent = []
    errors = []

    for _, rec in recipients_df.iterrows():
        dl_email = rec["dl_email"]
        actual_recipient = test_recipient if test_mode else dl_email

        # -----------------------------------------------------------------
        # 3. Query this DL's rows from the report
        # -----------------------------------------------------------------
        df = session.sql(f"""
            SELECT
              "District Leader & Area Filter"                                      AS district,
              "LocationDesc"                                                       AS location,
              "Monthly Employee Safety Behavior Observation Form Completion"       AS emp_obs,
              "Monthly Safety Committee Meeting Form Completion"                   AS safety_mtg,
              "Monthly Store Inspection Form Completion"                           AS store_insp,
              CASE WHEN "WKS+ Completion" IS NULL THEN '--'
                   ELSE ROUND("WKS+ Completion" * 100, 0)::VARCHAR || '%' END     AS wks_pct,
              CASE WHEN "WKS+ Completion" IS NULL THEN 0
                   ELSE "WKS+ Completion Encoded" END                             AS wks_enc,
              "Monthly Employee Safety Behavior Observation Form Encoded"          AS n1,
              "Monthly Safety Committee Meeting Form Encoded"                      AS n2,
              "Monthly Store Inspection Form Encoded"                              AS n3,
              "Chargeback"                                                         AS chargeback
            FROM WKS_POC.TRANSFORMATIONS.RISK_COMPLIANCE_REPORT
            WHERE "Compliance Proxy Date" = '{latest}'
              AND "DL Email Address" = '{dl_email}'
            ORDER BY district, location
        """).to_pandas()

        if df.empty:
            errors.append(f"SKIP {dl_email}: no rows in report for this period")
            continue

        df.columns = [c.lower() for c in df.columns]

        # -----------------------------------------------------------------
        # 4. Build HTML email
        # -----------------------------------------------------------------
        GREEN  = "#198754"; RED = "#c0392b"; NAVY = "#1b3a5c"
        SUB_BG = "#2a5b8a"; WHITE = "#ffffff"; LIGHT = "#f8fafc"

        def status_cell(val):
            bg = GREEN if val == "Completed" else RED
            return f'<td style="background:{bg};color:#fff;font-weight:600;text-align:center;padding:6px 8px;border:1px solid #ddd">{val}</td>'

        def money(v): return f"${float(v):,.2f}"

        def subtotal_row(d, cb, wp_sum, tp_sum, count):
            avg_tp = round(tp_sum / count) if count else 0
            wp_str = f"{round(wp_sum)}%" if wp_sum > 0 else "--"
            return (
                f'<tr style="background:{SUB_BG};color:{WHITE};font-weight:600">'
                f'<td colspan="2" style="padding:6px 10px;border:1px solid rgba(255,255,255,.2)">{d} TOTAL</td>'
                f'<td style="border:1px solid rgba(255,255,255,.2)"></td>'
                f'<td style="border:1px solid rgba(255,255,255,.2)"></td>'
                f'<td style="border:1px solid rgba(255,255,255,.2)"></td>'
                f'<td style="text-align:center;border:1px solid rgba(255,255,255,.2)">{wp_str}</td>'
                f'<td style="text-align:center;border:1px solid rgba(255,255,255,.2)">{avg_tp}%</td>'
                f'<td style="text-align:right;font-weight:700;padding:6px 8px;border:1px solid rgba(255,255,255,.2)">{money(cb)}</td>'
                f'</tr>'
            )

        rows_html = ""
        prev_district = None
        dist_cb = dist_wp_sum = dist_tp_sum = dist_count = 0
        grand_cb = grand_tp = grand_count = 0
        rows_list = list(df.itertuples(index=False))

        for idx, r in enumerate(rows_list):
            is_first = (r.district != prev_district)
            if is_first and prev_district is not None:
                rows_html += subtotal_row(prev_district, dist_cb, dist_wp_sum, dist_tp_sum, dist_count)
                dist_cb = dist_wp_sum = dist_tp_sum = dist_count = 0
            tp = round((int(r.n1)+int(r.n2)+int(r.n3)+int(r.wks_enc))/4*100)
            dist_cb += float(r.chargeback)
            try: dist_wp_sum += float(str(r.wks_pct).replace('%','').replace('--','0'))
            except: pass
            dist_tp_sum += tp; dist_count += 1
            grand_cb += float(r.chargeback); grand_tp += tp; grand_count += 1
            bg = WHITE if idx % 2 == 0 else LIGHT
            d_cell = r.district if is_first else ""
            cb_color = RED if float(r.chargeback) > 0 else GREEN
            rows_html += (
                f'<tr style="background:{bg}">'
                f'<td style="padding:6px 8px;border:1px solid #ddd">{d_cell}</td>'
                f'<td style="padding:6px 8px;border:1px solid #ddd">{r.location}</td>'
                + status_cell(r.emp_obs) + status_cell(r.safety_mtg) + status_cell(r.store_insp) +
                f'<td style="text-align:center;padding:6px 8px;border:1px solid #ddd">{r.wks_pct}</td>'
                f'<td style="text-align:center;padding:6px 8px;border:1px solid #ddd">{tp}%</td>'
                f'<td style="text-align:right;font-weight:700;color:{cb_color};padding:6px 8px;border:1px solid #ddd">{money(r.chargeback)}</td>'
                f'</tr>'
            )
            prev_district = r.district

        if prev_district:
            rows_html += subtotal_row(prev_district, dist_cb, dist_wp_sum, dist_tp_sum, dist_count)
        grand_avg = round(grand_tp / grand_count) if grand_count else 0
        rows_html += (
            f'<tr style="background:#0f2640;color:{WHITE};font-weight:700">'
            f'<td colspan="2" style="padding:8px 10px;border:1px solid rgba(255,255,255,.15)">GRAND TOTAL</td>'
            f'<td style="border:1px solid rgba(255,255,255,.15)"></td>'
            f'<td style="border:1px solid rgba(255,255,255,.15)"></td>'
            f'<td style="border:1px solid rgba(255,255,255,.15)"></td>'
            f'<td style="text-align:center;border:1px solid rgba(255,255,255,.15)">--</td>'
            f'<td style="text-align:center;border:1px solid rgba(255,255,255,.15)">{grand_avg}%</td>'
            f'<td style="text-align:right;padding:8px;border:1px solid rgba(255,255,255,.15)">{money(grand_cb)}</td>'
            f'</tr>'
        )

        th = lambda t: f'<th style="background:{NAVY};color:{WHITE};padding:9px 8px;text-align:center;font-size:12px;border:1px solid rgba(255,255,255,.2);line-height:1.3">{t}</th>'
        district_label = df["district"].iloc[0] if not df.empty else dl_email

        body = (
            f'<!DOCTYPE html><html><body style="font-family:-apple-system,BlinkMacSystemFont,Segoe UI,sans-serif;margin:0;padding:16px;background:#f0f4f8;color:#1e293b">'
            f'<div style="max-width:900px;margin:0 auto;background:#fff;border-radius:8px;padding:24px;box-shadow:0 2px 8px rgba(0,0,0,.08)">'
            f'<h1 style="font-size:20px;font-weight:700;color:#1b3a5c;margin:0 0 4px">Safety Compliance Reporting</h1>'
            f'<p style="margin:0 0 20px;color:#64748b;font-size:13px">Risk | Compliance Report | WKS Restaurant Group \u2014 {district_label} \u2014 {month_label} \u2014 Powered by Snowflake</p>'
            f'<table style="border-collapse:collapse;width:100%;font-size:12px"><thead><tr>'
            f'{th("District Leader & Area Filter")}{th("LocationDesc")}'
            f'{th("Monthly Employee Safety Behavior Observation Form Completion")}'
            f'{th("Monthly Safety Committee Meeting Form Completion")}'
            f'{th("Monthly Store Inspection Form Completion")}'
            f'{th("WKS+ Completion Status")}{th("Total %")}{th("Chargeback")}'
            f'</tr></thead><tbody>{rows_html}</tbody></table>'
            f'<p style="margin:20px 0 0;font-size:11px;color:#94a3b8">'
            f'Data source: WKS_POC.TRANSFORMATIONS.RISK_COMPLIANCE_REPORT | '
            f'Compliance period: {month_label} | Sent by Snowflake Task</p>'
            f'</div></body></html>'
        )

        # -----------------------------------------------------------------
        # 5. Send email (try/except so one failure doesn't stop the rest)
        # -----------------------------------------------------------------
        subject = f"WKS Compliance Report \u2014 {district_label} \u2014 {month_label}"
        try:
            session.call("SYSTEM$SEND_EMAIL", "WKS_COMPLIANCE_EMAIL_INT",
                         actual_recipient, subject, body, "text/html")
            tag = " [TEST -> " + actual_recipient + "]" if test_mode else ""
            sent.append(f"OK: {dl_email}{tag} ({len(df)} locations)")
        except Exception as e:
            errors.append(f"FAIL {dl_email} -> {actual_recipient}: {str(e)[:120]}")

    summary = f"Period: {month_label} | Sent: {len(sent)} | Errors: {len(errors)}"
    details = "\n".join(sent + errors)
    return summary + "\n" + details
$$;
