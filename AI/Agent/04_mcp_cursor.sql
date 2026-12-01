-- =====================================================================
-- AI/Agent/04_mcp_cursor.sql — Snowflake MCP Server for Cursor IDE
-- Run as ACCOUNTADMIN after 02_agent.sql (03_mcp_integration.sql
-- must run first to create WKS_MCP_ACCESS and its grants).
--
-- Creates:
--   WKS_POC.REPORTING.WKS_COMPLIANCE_CURSOR_MCP  — MCP server for Cursor
--   WKS_MCP_OAUTH_CURSOR                         — OAuth integration (Cursor)
--
-- Reuses (already created by 03_mcp_integration.sql):
--   WKS_MCP_ACCESS  — access role + warehouse/db/schema/agent/table grants
--
-- =====================================================================
-- HOW CURSOR OAUTH WORKS
-- =====================================================================
--
-- Cursor uses a CONFIDENTIAL OAuth client with both a CLIENT_ID and
-- CLIENT_SECRET stored in mcp.json (or env vars). When you click Sign In
-- in Cursor's MCP panel, it opens a browser for the Snowflake consent
-- screen. After approving, the token is stored and the tool appears.
--
-- REDIRECT URI:
--   The placeholder below is https://cursor.sh/oauth/callback. If Cursor
--   shows a redirect_uri_mismatch error when you sign in, update
--   OAUTH_REDIRECT_URI and re-run the CREATE OR REPLACE statement in
--   Section 3. The correct URI is shown in the error message.
--
-- =====================================================================

USE ROLE ACCOUNTADMIN;
USE DATABASE WKS_POC;
USE SCHEMA REPORTING;
USE WAREHOUSE INGESTION_WH;

-- =====================================================================
-- SECTION 1 — MCP SERVER OBJECT
-- =====================================================================

CREATE OR REPLACE MCP SERVER WKS_POC.REPORTING.WKS_COMPLIANCE_CURSOR_MCP
  FROM SPECIFICATION $$
  tools:
    - title: "WKS Compliance Agent"
      name: "wks_compliance_agent"
      type: "CORTEX_AGENT_RUN"
      identifier: "WKS_POC.REPORTING.WKS_COMPLIANCE_AGENT"
      description: >
        Ask questions about WKS restaurant safety compliance. Returns
        form completion rates, chargeback amounts, missing locations,
        and district or brand comparisons. Data is monthly. Examples:
        "Which locations are missing forms this month?",
        "What is the total chargeback by district?",
        "Show compliance rate by brand".
      annotations:
        readOnlyHint: true
        openWorldHint: false
  $$;

-- =====================================================================
-- SECTION 2 — GRANT ACCESS
-- =====================================================================
-- WKS_MCP_ACCESS and its grants (warehouse, database, schema, agent,
-- semantic view, table) were created in 03_mcp_integration.sql.

GRANT USAGE ON MCP SERVER WKS_POC.REPORTING.WKS_COMPLIANCE_CURSOR_MCP
  TO ROLE WKS_MCP_ACCESS;

-- =====================================================================
-- SECTION 3 — OAUTH INTEGRATION FOR CURSOR (CONFIDENTIAL client)
-- =====================================================================
-- Cursor sends both CLIENT_ID and CLIENT_SECRET during the token exchange.
-- Use OAUTH_CLIENT_TYPE = 'CONFIDENTIAL' to match.
--
-- If Cursor shows redirect_uri_mismatch when you Sign In:
--   1. Copy the URI from the error message
--   2. Update OAUTH_REDIRECT_URI below
--   3. Re-run this CREATE OR REPLACE statement only

CREATE OR REPLACE SECURITY INTEGRATION WKS_MCP_OAUTH_CURSOR
  TYPE = OAUTH
  OAUTH_CLIENT = CUSTOM
  ENABLED = TRUE
  OAUTH_CLIENT_TYPE = 'CONFIDENTIAL'
  OAUTH_REDIRECT_URI = 'https://cursor.sh/oauth/callback'
  OAUTH_USE_SECONDARY_ROLES = NONE
  ALLOWED_ROLES_LIST = ('WKS_MCP_ACCESS');

-- =====================================================================
-- SECTION 4 — GET MCP URL AND CREDENTIALS
-- =====================================================================
-- Run these two queries and copy the values into your mcp.json (Step 2
-- below) or set them as environment variables.

-- MCP server URL (paste into mcp.json "url" field):
SELECT
  'https://'
  || LOWER(CURRENT_ORGANIZATION_NAME()) || '-'
  || REPLACE(LOWER(CURRENT_ACCOUNT_NAME()), '_', '-')
  || '.snowflakecomputing.com/api/v2/databases/WKS_POC/schemas/REPORTING/mcp-servers/WKS_COMPLIANCE_CURSOR_MCP'
  AS mcp_server_url;

-- OAuth credentials (paste CLIENT_ID and OAUTH_CLIENT_SECRET into mcp.json):
SELECT SYSTEM$SHOW_OAUTH_CLIENT_SECRETS('WKS_MCP_OAUTH_CURSOR');

-- =====================================================================
-- SECTION 5 — CURSOR SETUP
-- =====================================================================
--
-- Step 1: Set environment variables (keeps secrets out of the config file).
--
--   macOS/Linux (add to ~/.zshrc or ~/.bashrc, then `source ~/.zshrc`):
--     export MCP_CLIENT_ID="<OAUTH_CLIENT_ID from Section 4>"
--     export MCP_CLIENT_SECRET="<OAUTH_CLIENT_SECRET from Section 4>"
--
--   Windows (PowerShell):
--     [Environment]::SetEnvironmentVariable("MCP_CLIENT_ID", "<id>", "User")
--     [Environment]::SetEnvironmentVariable("MCP_CLIENT_SECRET", "<secret>", "User")
--
-- Step 2: Edit ~/.cursor/mcp.json (macOS/Linux) or
--         %APPDATA%\Cursor\User\mcp.json (Windows).
--         Paste the mcp_server_url value from Section 4 into "url".
--
-- {
--   "mcpServers": {
--     "wks-compliance": {
--       "url": "<mcp_server_url from Section 4>",
--       "auth": {
--         "CLIENT_ID": "${env:MCP_CLIENT_ID}",
--         "CLIENT_SECRET": "${env:MCP_CLIENT_SECRET}"
--       }
--     }
--   }
-- }
--
-- Step 3: Restart Cursor (or Cursor → Settings → MCP → refresh icon).
--
-- Step 4: Cursor → Settings → MCP → find "wks-compliance" → Sign in.
--         A browser opens for Snowflake OAuth consent. Sign in and approve.
--
--         If you see redirect_uri_mismatch: copy the URI from the error,
--         update OAUTH_REDIRECT_URI in Section 3, re-run that statement,
--         then try Sign in again.
--
-- Step 5: Test in Cursor AI chat:
--         "Which locations are missing safety forms this month?"
--
-- =====================================================================
-- SECTION 6 — USER SETUP
-- =====================================================================
-- Each user needs WKS_MCP_ACCESS as their DEFAULT_ROLE:
--
--   GRANT ROLE WKS_MCP_ACCESS TO USER <snowflake_username>;
--   ALTER USER <snowflake_username>
--     SET DEFAULT_ROLE = 'WKS_MCP_ACCESS'
--         DEFAULT_WAREHOUSE = 'INGESTION_WH';
--
-- =====================================================================
-- SECTION 7 — CLEANUP
-- =====================================================================

-- DROP MCP SERVER   IF EXISTS WKS_POC.REPORTING.WKS_COMPLIANCE_CURSOR_MCP;
-- DROP SECURITY INTEGRATION IF EXISTS WKS_MCP_OAUTH_CURSOR;
