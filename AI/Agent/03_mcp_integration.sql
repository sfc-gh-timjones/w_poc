-- =====================================================================
-- AI/Agent/03_mcp_integration.sql — Snowflake MCP Server for Claude
-- Run as ACCOUNTADMIN after 02_agent.sql.
--
-- Creates:
--   WKS_MCP_ACCESS_WH                      — XS Gen2 warehouse (30s autosuspend)
--   WKS_POC.REPORTING.WKS_COMPLIANCE_MCP  — MCP server object
--   WKS_MCP_ACCESS                         — dedicated access role
--   WKS_MCP_OAUTH                          — OAuth integration (claude.ai web)
--
-- =====================================================================
-- HOW MCP AUTHENTICATION WORKS
-- =====================================================================
--
-- There are two ways to connect Claude to this MCP server:
--
-- OPTION A: claude.ai (web) — OAuth 2.0 + PKCE
--   Claude.ai opens a Snowflake login page in your browser, you sign
--   in, approve consent, and Claude stores a short-lived token. This
--   is the most secure and user-friendly flow.
--   Setup: create the OAuth integration below, then add the connector
--   in Claude.ai Settings → Connectors with the client ID.
--
-- OPTION B: Claude Desktop — PAT (Programmatic Access Token)
--   Claude Desktop uses the mcp-remote npm library which starts OAuth
--   by calling Dynamic Client Registration (DCR). Snowflake does NOT
--   have a DCR endpoint, so the OAuth flow fails at the first step —
--   before any login screen appears. The workaround is a PAT: a
--   long-lived bearer token you embed in claude_desktop_config.json.
--   See the PAT setup instructions at the bottom of this file.
--
-- PER-USER ACCESS WITH PATs:
--   Each user generates their own PAT scoped to WKS_MCP_ACCESS.
--   The PAT authenticates as that specific Snowflake user. If you
--   also apply a Row Access Policy (like row_access_policy_demo.sql)
--   with predicate CURRENT_USER_EMAIL() = "DL Email Address", then
--   each DL automatically sees only their own locations, even though
--   everyone uses the same WKS_MCP_ACCESS role.
--
-- =====================================================================

USE ROLE ACCOUNTADMIN;
USE DATABASE WKS_POC;
USE SCHEMA REPORTING;
USE WAREHOUSE INGESTION_WH;

-- =====================================================================
-- SECTION 1 — WAREHOUSE
-- =====================================================================
-- Dedicated XSmall warehouse for MCP sessions. Gen2 is the default for
-- all new standard Snowflake warehouses (no extra parameter needed).

CREATE WAREHOUSE IF NOT EXISTS WKS_MCP_ACCESS_WH
  WAREHOUSE_SIZE   = 'XSMALL'
  AUTO_SUSPEND     = 30
  AUTO_RESUME      = TRUE
  COMMENT          = 'Dedicated warehouse for MCP server access (AI clients)';

-- =====================================================================
-- SECTION 2 — MCP SERVER OBJECT
-- =====================================================================

-- Exposes WKS_COMPLIANCE_AGENT as the single tool on this MCP server.
-- The agent handles all orchestration; external clients don't need to
-- know about the semantic view or warehouse.
CREATE OR REPLACE MCP SERVER WKS_POC.REPORTING.WKS_COMPLIANCE_MCP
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
-- SECTION 3 — ACCESS ROLE + GRANT CHAIN
-- =====================================================================

CREATE ROLE IF NOT EXISTS WKS_MCP_ACCESS;

-- Required for Cortex Agents API calls
GRANT DATABASE ROLE SNOWFLAKE.CORTEX_AGENT_USER TO ROLE WKS_MCP_ACCESS;

-- Object access chain
GRANT USAGE  ON WAREHOUSE WKS_MCP_ACCESS_WH                         TO ROLE WKS_MCP_ACCESS;
GRANT USAGE  ON DATABASE  WKS_POC                                   TO ROLE WKS_MCP_ACCESS;
GRANT USAGE  ON SCHEMA    WKS_POC.REPORTING                         TO ROLE WKS_MCP_ACCESS;
GRANT USAGE  ON MCP SERVER WKS_POC.REPORTING.WKS_COMPLIANCE_MCP     TO ROLE WKS_MCP_ACCESS;  -- also run this in 04 if needed
GRANT USAGE  ON AGENT WKS_POC.REPORTING.WKS_COMPLIANCE_AGENT        TO ROLE WKS_MCP_ACCESS;
GRANT SELECT ON SEMANTIC VIEW WKS_POC.REPORTING.WKS_COMPLIANCE_ANALYST TO ROLE WKS_MCP_ACCESS;
GRANT SELECT ON TABLE WKS_POC.TRANSFORMATIONS.RISK_COMPLIANCE_REPORT   TO ROLE WKS_MCP_ACCESS;

-- Grant to SYSADMIN so admins can manage the role
GRANT ROLE WKS_MCP_ACCESS TO ROLE SYSADMIN;

-- Assign the role to users who need MCP access.
-- Each user generates their own PAT; the token authenticates AS that user.
-- If a Row Access Policy is applied to RISK_COMPLIANCE_REPORT using
-- CURRENT_USER_EMAIL() = "DL Email Address", each DL sees only their rows.
--
-- To add a user:
--   GRANT ROLE WKS_MCP_ACCESS TO USER <snowflake_username>;
--   ALTER USER <snowflake_username>
--     SET DEFAULT_ROLE = 'WKS_MCP_ACCESS'
--         DEFAULT_WAREHOUSE = 'WKS_MCP_ACCESS_WH';

-- =====================================================================
-- SECTION 4 — OAUTH INTEGRATION (claude.ai web only)
-- =====================================================================
-- Use OAUTH_CLIENT_TYPE = 'PUBLIC' for Claude.ai (web). Claude requests
-- session:role:all scope; the session uses the user's DEFAULT_ROLE.
-- Set each user's DEFAULT_ROLE = 'WKS_MCP_ACCESS' (see Section 2).

CREATE OR REPLACE SECURITY INTEGRATION WKS_MCP_OAUTH
  TYPE = OAUTH
  OAUTH_CLIENT = CUSTOM
  ENABLED = TRUE
  OAUTH_CLIENT_TYPE = 'PUBLIC'
  OAUTH_REDIRECT_URI = 'https://claude.ai/api/mcp/auth_callback'
  OAUTH_USE_SECONDARY_ROLES = NONE
  ALLOWED_ROLES_LIST = ('WKS_MCP_ACCESS');

-- Retrieve the client ID to paste into Claude.ai connector setup:
SELECT SYSTEM$SHOW_OAUTH_CLIENT_SECRETS('WKS_MCP_OAUTH');
-- Use the value in oauth_client_id as your Client ID in Claude.ai.
-- No client secret is needed for a PUBLIC (PKCE) client.
SELECT 
    PARSE_JSON($1):OAUTH_CLIENT_ID::STRING AS client_id,
    PARSE_JSON($1):OAUTH_CLIENT_SECRET::STRING AS client_secret,
    PARSE_JSON($1):OAUTH_CLIENT_SECRET_2::STRING AS client_secret_2
FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()));

-- =====================================================================
-- SECTION 5 — VERIFY
-- =====================================================================

SHOW MCP SERVERS IN SCHEMA WKS_POC.REPORTING;
DESCRIBE MCP SERVER WKS_POC.REPORTING.WKS_COMPLIANCE_MCP;

SELECT
    'https://' ||
    REPLACE(LOWER(CURRENT_ORGANIZATION_NAME() || '-' || CURRENT_ACCOUNT_NAME()), '_', '-') ||
    '.snowflakecomputing.com/api/v2/databases/WKS_POC/schemas/REPORTING/mcp-servers/WKS_COMPLIANCE_MCP' AS mcp_server_url;

-- =====================================================================
-- SECTION 6 — CLAUDE DESKTOP SETUP (PAT auth — Option B)
-- =====================================================================
--
-- Step 1: Generate a PAT for each user who needs access.
--   In Snowsight: Admin → Security → Programmatic Access Tokens
--   → Generate Token
--   - Role: WKS_MCP_ACCESS
--   - Expiry: set an expiry (e.g. 90 days)
--   - Copy the token secret — you only see it once.
--
-- Step 2: Find your account URL.
--   In Snowsight: Admin → Accounts → copy the account URL.
--   It looks like: sfsenorthamerica-<account_name>.snowflakecomputing.com
--   IMPORTANT: Use hyphens (-) not underscores (_) in the hostname.
--
-- Step 3: Edit Claude Desktop config.
--   File location:
--     macOS:   ~/Library/Application Support/Claude/claude_desktop_config.json
--     Windows: %APPDATA%\Claude\claude_desktop_config.json
--
--   Add (or merge) the following JSON — replace <placeholders>:
--
-- {
--   "mcpServers": {
--     "wks-compliance": {
--       "url": "https://<ORG_NAME>-<ACCOUNT_NAME>.snowflakecomputing.com/api/v2/databases/WKS_POC/schemas/REPORTING/mcp-servers/WKS_COMPLIANCE_MCP",
--       "headers": {
--         "Authorization": "Bearer <YOUR_PAT_TOKEN_SECRET>",
--         "X-Snowflake-Authorization-Token-Type": "PROGRAMMATIC_ACCESS_TOKEN"
--       }
--     }
--   }
-- }
--
-- Step 4: Restart Claude Desktop. The WKS Compliance Agent tool should
--   appear under Tools (hammer icon) in any new conversation.
--
-- Step 5: Test by asking: "Which locations are missing forms this month?"
--
-- =====================================================================
-- SECTION 7 — CLEANUP (run when demo is done)
-- =====================================================================

-- DROP MCP SERVER   IF EXISTS WKS_POC.REPORTING.WKS_COMPLIANCE_MCP;
-- DROP SECURITY INTEGRATION IF EXISTS WKS_MCP_OAUTH;
-- REVOKE ROLE WKS_MCP_ACCESS FROM ROLE SYSADMIN;
-- DROP ROLE      IF EXISTS WKS_MCP_ACCESS;
-- DROP WAREHOUSE IF EXISTS WKS_MCP_ACCESS_WH;
