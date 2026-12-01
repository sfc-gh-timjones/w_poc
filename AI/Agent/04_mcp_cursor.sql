-- =====================================================================
-- AI/Agent/04_mcp_cursor.sql — Snowflake MCP Server for Cursor IDE
-- Run as ACCOUNTADMIN after 02_agent.sql.
-- Self-contained: runs correctly whether or not 03_mcp_integration.sql
-- has been run first. All shared objects use IF NOT EXISTS.
--
-- Creates:
--   WKS_MCP_ACCESS_WH                             — XS Gen2 warehouse (30s autosuspend)
--   WKS_MCP_ACCESS                                — dedicated access role + all grants
--   WKS_POC.REPORTING.WKS_COMPLIANCE_CURSOR_MCP  — MCP server for Cursor
--   WKS_MCP_OAUTH_CURSOR                          — OAuth integration (Cursor)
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
--   shows a redirect_uri_mismatch error when you sign in, copy the URI
--   from the error, update OAUTH_REDIRECT_URI in Section 4, and re-run
--   that CREATE OR REPLACE statement only.
--
-- =====================================================================

USE ROLE ACCOUNTADMIN;
USE DATABASE WKS_POC;
USE SCHEMA REPORTING;
USE WAREHOUSE INGESTION_WH;

-- =====================================================================
-- SECTION 1 — WAREHOUSE
-- =====================================================================
-- XSmall Gen2 warehouse dedicated to MCP sessions. Gen2 is the default
-- for all new standard Snowflake warehouses (no extra flag needed).
-- Using IF NOT EXISTS so this is safe to re-run alongside script 03.

CREATE WAREHOUSE IF NOT EXISTS WKS_MCP_ACCESS_WH
  WAREHOUSE_SIZE   = 'XSMALL'
  AUTO_SUSPEND     = 30
  AUTO_RESUME      = TRUE
  COMMENT          = 'Dedicated warehouse for MCP server access (AI clients)';

-- =====================================================================
-- SECTION 2 — ACCESS ROLE
-- =====================================================================

CREATE ROLE IF NOT EXISTS WKS_MCP_ACCESS;

-- Required for Cortex Agents API calls
GRANT DATABASE ROLE SNOWFLAKE.CORTEX_AGENT_USER TO ROLE WKS_MCP_ACCESS;

-- Full grant chain
GRANT USAGE  ON WAREHOUSE WKS_MCP_ACCESS_WH                              TO ROLE WKS_MCP_ACCESS;
GRANT USAGE  ON DATABASE  WKS_POC                                         TO ROLE WKS_MCP_ACCESS;
GRANT USAGE  ON SCHEMA    WKS_POC.REPORTING                               TO ROLE WKS_MCP_ACCESS;
GRANT USAGE  ON SCHEMA    WKS_POC.TRANSFORMATIONS                         TO ROLE WKS_MCP_ACCESS;
GRANT USAGE  ON AGENT     WKS_POC.REPORTING.WKS_COMPLIANCE_AGENT          TO ROLE WKS_MCP_ACCESS;
GRANT SELECT ON SEMANTIC VIEW WKS_POC.REPORTING.WKS_COMPLIANCE_ANALYST    TO ROLE WKS_MCP_ACCESS;
GRANT SELECT ON TABLE     WKS_POC.TRANSFORMATIONS.RISK_COMPLIANCE_REPORT  TO ROLE WKS_MCP_ACCESS;

-- Grant to SYSADMIN so admins can manage the role
GRANT ROLE WKS_MCP_ACCESS TO ROLE SYSADMIN;

-- =====================================================================
-- SECTION 3 — MCP SERVER OBJECT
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

GRANT USAGE ON MCP SERVER WKS_POC.REPORTING.WKS_COMPLIANCE_CURSOR_MCP
  TO ROLE WKS_MCP_ACCESS;

-- =====================================================================
-- SECTION 4 — OAUTH INTEGRATION FOR CURSOR (CONFIDENTIAL client)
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
-- SECTION 5 — GET MCP URL AND CREDENTIALS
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
-- SECTION 6 — CURSOR SETUP
-- =====================================================================
--
-- Step 1: Set environment variables (keeps secrets out of the config file).
--
--   macOS/Linux (add to ~/.zshrc or ~/.bashrc, then `source ~/.zshrc`):
--     export MCP_CLIENT_ID="<OAUTH_CLIENT_ID from Section 5>"
--     export MCP_CLIENT_SECRET="<OAUTH_CLIENT_SECRET from Section 5>"
--
--   Windows (PowerShell):
--     [Environment]::SetEnvironmentVariable("MCP_CLIENT_ID", "<id>", "User")
--     [Environment]::SetEnvironmentVariable("MCP_CLIENT_SECRET", "<secret>", "User")
--
-- Step 2: Edit ~/.cursor/mcp.json (macOS/Linux) or
--         %APPDATA%\Cursor\User\mcp.json (Windows).
--         Paste the mcp_server_url value from Section 5 into "url".
--
-- {
--   "mcpServers": {
--     "wks-compliance": {
--       "url": "<mcp_server_url from Section 5>",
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
--         update OAUTH_REDIRECT_URI in Section 4, re-run that statement,
--         then try Sign in again.
--
-- Step 5: Test in Cursor AI chat:
--         "Which locations are missing safety forms this month?"
--
-- =====================================================================
-- SECTION 7 — USER SETUP
-- =====================================================================
-- Each user needs WKS_MCP_ACCESS as their DEFAULT_ROLE and
-- WKS_MCP_ACCESS_WH as their DEFAULT_WAREHOUSE:
--
--   GRANT ROLE WKS_MCP_ACCESS TO USER <snowflake_username>;
--   ALTER USER <snowflake_username>
--     SET DEFAULT_ROLE      = 'WKS_MCP_ACCESS'
--         DEFAULT_WAREHOUSE = 'WKS_MCP_ACCESS_WH';
--
-- =====================================================================
-- SECTION 8 — CLEANUP
-- =====================================================================

-- DROP MCP SERVER   IF EXISTS WKS_POC.REPORTING.WKS_COMPLIANCE_CURSOR_MCP;
-- DROP SECURITY INTEGRATION IF EXISTS WKS_MCP_OAUTH_CURSOR;
-- (Shared objects — only drop if you are also cleaning up script 03):
-- REVOKE ROLE WKS_MCP_ACCESS FROM ROLE SYSADMIN;
-- DROP ROLE      IF EXISTS WKS_MCP_ACCESS;
-- DROP WAREHOUSE IF EXISTS WKS_MCP_ACCESS_WH;
