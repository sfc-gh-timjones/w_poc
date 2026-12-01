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
-- Cursor supports remote MCP servers via mcp.json with an OAuth flow.
-- It opens a browser window for the Snowflake consent screen, then
-- handles the redirect internally.
--
-- OAuth client type: PUBLIC (PKCE — no client secret needed)
--   Snowflake does not allow http://localhost redirect URIs without an
--   account-level TLS override. Use PUBLIC + PKCE (same as claude.ai web)
--   to avoid localhost TLS issues. No CLIENT_SECRET is sent.
--
-- REDIRECT URI:
--   The redirect URI Cursor uses is revealed when you first click Sign In
--   in Cursor's MCP panel. If the initial OAuth attempt shows a redirect
--   mismatch error, update OAUTH_REDIRECT_URI below and re-run this script.
--   Current placeholder: https://cursor.sh/oauth/callback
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
-- SECTION 3 — OAUTH INTEGRATION FOR CURSOR
-- =====================================================================
-- PUBLIC client type (PKCE) — no client secret is exchanged.
-- Snowflake rejects http://localhost redirect URIs (requires TLS unless
-- an account parameter is set that is unavailable here). The placeholder
-- https://cursor.sh/oauth/callback works for the initial setup. If Cursor
-- uses a different redirect URI, update OAUTH_REDIRECT_URI and re-run.

CREATE OR REPLACE SECURITY INTEGRATION WKS_MCP_OAUTH_CURSOR
  TYPE = OAUTH
  OAUTH_CLIENT = CUSTOM
  ENABLED = TRUE
  OAUTH_CLIENT_TYPE = 'PUBLIC'
  OAUTH_REDIRECT_URI = 'https://cursor.sh/oauth/callback'
  OAUTH_USE_SECONDARY_ROLES = NONE
  ALLOWED_ROLES_LIST = ('WKS_MCP_ACCESS');

-- Retrieve Client ID (PUBLIC client — no secret needed in mcp.json):
SELECT SYSTEM$SHOW_OAUTH_CLIENT_SECRETS('WKS_MCP_OAUTH_CURSOR');
-- Copy the OAUTH_CLIENT_ID value for the mcp.json config below.

-- =====================================================================
-- SECTION 4 — VERIFY
-- =====================================================================

SHOW MCP SERVERS IN SCHEMA WKS_POC.REPORTING;

-- =====================================================================
-- SECTION 5 — CURSOR SETUP
-- =====================================================================
--
-- Step 1: Set an environment variable for the client ID.
--   (Keeps the ID out of the config file — optional but recommended.)
--
--   macOS/Linux (add to ~/.zshrc or ~/.bashrc, then `source ~/.zshrc`):
--     export SNOWFLAKE_MCP_CLIENT_ID="<OAUTH_CLIENT_ID from Section 3>"
--
--   Windows (PowerShell):
--     [Environment]::SetEnvironmentVariable("SNOWFLAKE_MCP_CLIENT_ID", "<id>", "User")
--
-- Step 2: Edit ~/.cursor/mcp.json (macOS/Linux) or
--         %APPDATA%\Cursor\User\mcp.json (Windows).
--         Add the following block (merge with any existing mcpServers):
--
-- {
--   "mcpServers": {
--     "wks-compliance": {
--       "url": "https://sfsenorthamerica-<account>.snowflakecomputing.com/api/v2/databases/WKS_POC/schemas/REPORTING/mcp-servers/WKS_COMPLIANCE_CURSOR_MCP",
--       "auth": {
--         "CLIENT_ID": "${env:SNOWFLAKE_MCP_CLIENT_ID}"
--       }
--     }
--   }
-- }
--
-- IMPORTANT: Replace <account> with your Snowflake account name.
-- Use hyphens (-) not underscores (_) in the hostname.
-- Example: sfsenorthamerica-grace_account.snowflakecomputing.com
--       -> sfsenorthamerica-grace-account.snowflakecomputing.com
--
-- If you prefer not to use an env var, paste the client ID directly:
--   "CLIENT_ID": "<OAUTH_CLIENT_ID value>"
--
-- Step 3: Restart Cursor (or reload MCP: Cursor → Settings → MCP →
--         click the refresh icon).
--
-- Step 4: In Cursor → Settings → MCP, find "wks-compliance" and click
--         Sign in. A browser window opens for Snowflake OAuth consent.
--         Sign in with your Snowflake credentials and approve the request.
--
--         If you see a redirect_uri_mismatch error:
--           - Copy the redirect URI shown in the error
--           - Update OAUTH_REDIRECT_URI in Section 3 above
--           - Re-run the CREATE OR REPLACE SECURITY INTEGRATION statement
--           - Try Sign in again
--
-- Step 5: The WKS Compliance Agent tool appears in Cursor's tool list.
--         Test: in Cursor AI chat, ask "Which locations are missing safety
--         forms this month?" — the agent should return a table of results.
--
-- =====================================================================
-- SECTION 6 — USER SETUP (for each Snowflake user who needs Cursor access)
-- =====================================================================
--
-- Each user authenticates with their own Snowflake credentials via OAuth.
-- Their DEFAULT_ROLE must be WKS_MCP_ACCESS.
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
