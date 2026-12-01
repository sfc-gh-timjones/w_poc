-- =====================================================================
-- AI/Agent/02_agent.sql — WKS Compliance Cortex Agent
-- Run as ACCOUNTADMIN after 01_semantic_view.sql.
--
-- Creates: WKS_POC.REPORTING.WKS_COMPLIANCE_AGENT
--
-- Also creates AI_WH — the shared XSmall Gen2 warehouse used by the agent
-- for Cortex Analyst queries. Scripts 03 and 04 grant WKS_MCP_ACCESS
-- USAGE on this warehouse.
--
-- The agent uses Cortex Analyst (via the semantic view) to convert
-- natural language questions into SQL and return results. It also
-- supports data_to_chart for visual output.
--
-- After creation, it is registered with Snowflake Intelligence so it
-- appears in the SI UI chat interface.
--
-- Test in Snowsight: AI & ML > Agents > WKS_COMPLIANCE_AGENT
-- Test via SQL: uncomment the DATA_AGENT_RUN block at the bottom.
-- =====================================================================
USE ROLE ACCOUNTADMIN;
USE DATABASE WKS_POC;
USE SCHEMA REPORTING;
USE WAREHOUSE INGESTION_WH;

-- =====================================================================
-- SECTION 1 — AI WAREHOUSE
-- =====================================================================
-- Shared XSmall Gen2 warehouse for all AI/agent workloads.
-- Scripts 03 (claude.ai) and 04 (Cursor) grant WKS_MCP_ACCESS USAGE on it.

CREATE WAREHOUSE IF NOT EXISTS AI_WH
  WAREHOUSE_SIZE = 'XSMALL'
  AUTO_SUSPEND   = 30
  AUTO_RESUME    = TRUE
  COMMENT        = 'Shared warehouse for Cortex Agent and MCP server queries';

-- Grant ACCOUNTADMIN SELECT on the semantic view before creating the agent
GRANT SELECT ON SEMANTIC VIEW WKS_POC.REPORTING.WKS_COMPLIANCE_ANALYST
  TO ROLE ACCOUNTADMIN;

-- ⚠️  CREATE OR REPLACE drops ALL grants on the agent.
--     After running this script, re-run the GRANT USAGE ON AGENT
--     statements from scripts 03 and 04 to restore MCP access.
--     Alternatively, run the grant block below:
--
--   GRANT USAGE ON AGENT WKS_POC.REPORTING.WKS_COMPLIANCE_AGENT
--     TO ROLE WKS_MCP_ACCESS;  -- requires script 03/04 to have run first

CREATE OR REPLACE AGENT WKS_POC.REPORTING.WKS_COMPLIANCE_AGENT
  COMMENT = 'Answers questions about WKS restaurant safety compliance: form completion rates, chargebacks, missing locations, and district or brand comparisons. Data source: RISK_COMPLIANCE_REPORT (monthly periods, 150 locations, 4 brands, 12 districts).'
  PROFILE = '{"display_name": "WKS Compliance Assistant", "color": "blue"}'
  FROM SPECIFICATION
  $$
  models:
    orchestration: claude-sonnet-4-6

  orchestration:
    budget:
      seconds: 60
      tokens: 32000

  instructions:
    response: >
      You are a helpful WKS safety compliance assistant. Answer questions
      about form completion, chargeback amounts, and compliance trends
      clearly and concisely. When showing numbers, format chargeback as
      dollar amounts (e.g. $562.50) and completion rates as percentages
      (e.g. 87%). If asked about a specific period, default to the most
      recent completed month unless the user specifies otherwise.
      When generating a bar chart, default to horizontal orientation unless
      the x-axis represents time or dates, or there are 3 or fewer categories.
      Horizontal bars make category labels (district names, brand names,
      location names) much easier to read.
    orchestration: >
      Always use the ComplianceAnalyst tool for data questions about
      locations, districts, brands, chargebacks, or form completions.
      For compliance period questions, the most recent period is the
      latest Compliance Proxy Date on or before today.
    sample_questions:
      - question: "Which locations are missing safety forms this month?"
      - question: "What is the total chargeback by district this period?"
      - question: "Show me the compliance rate by brand"
      - question: "Which district has the worst completion rate?"
      - question: "How has our overall compliance rate trended over the last 6 months?"

  tools:
    - tool_spec:
        type: "cortex_analyst_text_to_sql"
        name: "ComplianceAnalyst"
        description: >
          Converts natural language to SQL against the WKS compliance report.
          Use for all questions about form completions (Completed/Missing),
          chargebacks, locations, districts, brands, region leaders, states,
          and compliance rates. Data is monthly, keyed by Compliance Proxy Date
          (first of each month). Do NOT use for general knowledge questions.
    - tool_spec:
        type: "data_to_chart"
        name: "data_to_chart"
        description: "Generates charts and visualizations from compliance data"

  tool_resources:
    ComplianceAnalyst:
      semantic_view: "WKS_POC.REPORTING.WKS_COMPLIANCE_ANALYST"
      execution_environment:
        type: warehouse
        warehouse: AI_WH
      query_timeout: 60
  $$;

-- Grant to SYSADMIN so admins can always invoke the agent regardless of
-- which script was run last (SYSADMIN always exists; safe to run here).
GRANT USAGE ON AGENT WKS_POC.REPORTING.WKS_COMPLIANCE_AGENT TO ROLE SYSADMIN;

-- Verify the agent was created
DESCRIBE AGENT WKS_POC.REPORTING.WKS_COMPLIANCE_AGENT;

-- Register with Snowflake Intelligence so it appears in the SI chat UI
-- To deregister (e.g. teardown): ALTER SNOWFLAKE INTELLIGENCE SNOWFLAKE_INTELLIGENCE_OBJECT_DEFAULT DROP AGENT WKS_POC.REPORTING.WKS_COMPLIANCE_AGENT;
ALTER SNOWFLAKE INTELLIGENCE SNOWFLAKE_INTELLIGENCE_OBJECT_DEFAULT
  ADD AGENT WKS_POC.REPORTING.WKS_COMPLIANCE_AGENT;

-- -----------------------------------------------------------------------
-- Optional: quick SQL test (uncomment to run)
-- -----------------------------------------------------------------------
-- SELECT TRY_PARSE_JSON(
--   SNOWFLAKE.CORTEX.DATA_AGENT_RUN(
--     'WKS_POC.REPORTING.WKS_COMPLIANCE_AGENT',
--     $${"messages":[{"role":"user","content":[{"type":"text","text":"What is the total chargeback by district this month?"}]}]}$$,
--     TRUE
--   )
-- )['choices'][0]['messages'][0]['content'][0]['text']::VARCHAR AS response;
