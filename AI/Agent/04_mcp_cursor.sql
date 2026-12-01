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
--
-- =====================================================================
-- AUTHENTICATION: PAT (Programmatic Access Token)
-- =====================================================================
--
-- Cursor initiates OAuth using http://localhost:8787/callback as its
-- redirect URI. Snowflake rejects http://localhost redirect URIs (requires
-- TLS) unless a specific account parameter is enabled — which is not
-- available on most accounts. The result is a "redirect_uri mismatch" error
-- even if you correctly register the URI.
--
-- Use a PAT instead. It bypasses OAuth entirely and works identically to
-- the Claude Desktop setup in script 03. Each user generates their own
-- PAT scoped to WKS_MCP_ACCESS, and Snowflake enforces identity and RBAC
-- normally. If a Row Access Policy is applied to RISK_COMPLIANCE_REPORT
-- with predicate CURRENT_USER_EMAIL() = "DL Email Address", each DL
-- automatically sees only their own data.
--
-- =====================================================================

USE ROLE ACCOUNTADMIN;
USE DATABASE WKS_POC;
USE SCHEMA REPORTING;
USE WAREHOUSE INGESTION_WH;

-- =====================================================================
-- SECTION 1 — WAREHOUSE
-- =====================================================================
-- XSmall Gen2 dedicated to MCP sessions. IF NOT EXISTS is safe if
-- script 03 was already run.

CREATE WAREHOUSE IF NOT EXISTS WKS_MCP_ACCESS_WH
  WAREHOUSE_SIZE   = 'XSMALL'
  AUTO_SUSPEND     = 30
  AUTO_RESUME      = TRUE
  COMMENT          = 'Dedicated warehouse for MCP server access (AI clients)';

-- =====================================================================
-- SECTION 2 — ACCESS ROLE + GRANT CHAIN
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
-- SECTION 5 — CREATE PAT FOR CURRENT USER
-- =====================================================================
-- Generates a 90-day PAT for whoever is running this script.
-- The PAT is scoped to WKS_MCP_ACCESS — even if your Snowflake user
-- has ACCOUNTADMIN, the token can only be used with that role.
--
-- ⚠️  COPY token_secret FROM THE RESULT — it is only shown once.
--     Paste it into mcp.json or set it as SNOWFLAKE_MCP_PAT (Section 6).

DECLARE
  username VARCHAR DEFAULT CURRENT_USER();
  stmt     VARCHAR;
  res      RESULTSET;
BEGIN
  stmt := 'ALTER USER ' || username || '
    ADD PROGRAMMATIC ACCESS TOKEN WKS_CURSOR_MCP_PAT
    ROLE_RESTRICTION = ''WKS_MCP_ACCESS''
    DAYS_TO_EXPIRY   = 90
    COMMENT          = ''Cursor IDE access to WKS Compliance MCP server''';
  res := (EXECUTE IMMEDIATE stmt);
  RETURN TABLE(res);
END;

-- To remove the PAT later (cleanup):
-- EXECUTE IMMEDIATE 'ALTER USER ' || CURRENT_USER() || ' REMOVE PROGRAMMATIC ACCESS TOKEN WKS_CURSOR_MCP_PAT';

-- =====================================================================
-- SECTION 6 — GET MCP SERVER URL
-- =====================================================================
-- Run this query and copy the value into your mcp.json "url" field.

SELECT
  'https://'
  || LOWER(CURRENT_ORGANIZATION_NAME()) || '-'
  || REPLACE(LOWER(CURRENT_ACCOUNT_NAME()), '_', '-')
  || '.snowflakecomputing.com/api/v2/databases/WKS_POC/schemas/REPORTING/mcp-servers/WKS_COMPLIANCE_CURSOR_MCP'
  AS mcp_server_url;

-- =====================================================================
-- SECTION 7 — CURSOR SETUP (PAT auth)
-- =====================================================================
--
-- Step 1: Copy the token_secret value from the Section 5 result above.
--
-- Step 2: Set an environment variable for the token.
--
--   macOS/Linux (add to ~/.zshrc or ~/.bashrc, then `source ~/.zshrc`):
--     export SNOWFLAKE_MCP_PAT="<token secret from Step 1>"
--
--   Windows (PowerShell):
--     [Environment]::SetEnvironmentVariable("SNOWFLAKE_MCP_PAT", "<token>", "User")
--
-- Step 3: Edit ~/.cursor/mcp.json (macOS/Linux) or
--         %APPDATA%\Cursor\User\mcp.json (Windows).
--         Paste the mcp_server_url value from Section 6 into "url".
--
-- {
--   "mcpServers": {
--     "wks-compliance": {
--       "url": "<mcp_server_url from Section 4>",
--       "headers": {
--         "Authorization": "Bearer ${env:SNOWFLAKE_MCP_PAT}",
--         "X-Snowflake-Authorization-Token-Type": "PROGRAMMATIC_ACCESS_TOKEN"
--       }
--     }
--   }
-- }
--
-- Step 4: Restart Cursor (or Cursor → Settings → MCP → refresh icon).
--
-- Step 5: The WKS Compliance Agent tool appears in Cursor's tool list.
--         Test: in Cursor AI chat, ask "Which locations are missing
--         safety forms this month?"
--
-- Why not OAuth?
--   Cursor uses http://localhost:8787/callback as its redirect URI.
--   Snowflake requires HTTPS for redirect URIs. The account parameter
--   that bypasses this restriction (OAUTH_ALLOW_NON_TLS_REDIRECT_URI)
--   is not available on most Snowflake accounts. PAT is the workaround.
--
-- =====================================================================
-- SECTION 8 — USER SETUP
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
-- SECTION 9 — CLEANUP
-- =====================================================================

-- DROP MCP SERVER IF EXISTS WKS_POC.REPORTING.WKS_COMPLIANCE_CURSOR_MCP;
-- EXECUTE IMMEDIATE 'ALTER USER ' || CURRENT_USER() || ' REMOVE PROGRAMMATIC ACCESS TOKEN WKS_CURSOR_MCP_PAT';
-- (Shared objects — only drop if also cleaning up script 03):
-- REVOKE ROLE WKS_MCP_ACCESS FROM ROLE SYSADMIN;
-- DROP ROLE      IF EXISTS WKS_MCP_ACCESS;
-- DROP WAREHOUSE IF EXISTS WKS_MCP_ACCESS_WH;
