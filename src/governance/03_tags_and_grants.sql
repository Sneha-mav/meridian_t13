-- Phase 4, step 4. Tags and permissions.
-- Run this file AFTER the pipeline has rebuilt the Gold tables, on your SQL warehouse.
-- Safe to rerun.

DECLARE OR REPLACE VARIABLE target_catalog STRING;
SET VAR target_catalog = {{catalog}};
USE CATALOG IDENTIFIER(target_catalog);

-- PART A. Every schema gets its layer and its sensitivity.
ALTER SCHEMA landing SET TAGS ('medallion_layer' = 'landing', 'sensitivity' = 'confidential');
ALTER SCHEMA bronze  SET TAGS ('medallion_layer' = 'bronze',  'sensitivity' = 'confidential');
ALTER SCHEMA silver  SET TAGS ('medallion_layer' = 'silver',  'sensitivity' = 'confidential');
ALTER SCHEMA gold    SET TAGS ('medallion_layer' = 'gold',    'sensitivity' = 'internal');
ALTER SCHEMA gov     SET TAGS ('medallion_layer' = 'support', 'sensitivity' = 'confidential');
ALTER SCHEMA ops     SET TAGS ('medallion_layer' = 'support', 'sensitivity' = 'internal');

-- PART B. Sensitive columns in Gold. These also have a mask.
ALTER MATERIALIZED VIEW gold.dim_customer ALTER COLUMN phone
  SET TAGS ('sensitivity' = 'confidential', 'pii_type' = 'contact');
ALTER MATERIALIZED VIEW gold.dim_customer ALTER COLUMN account_balance
  SET TAGS ('sensitivity' = 'confidential', 'pii_type' = 'financial');
ALTER MATERIALIZED VIEW gold.dim_supplier ALTER COLUMN account_balance
  SET TAGS ('sensitivity' = 'confidential', 'pii_type' = 'financial');

-- PART C. The same data in Silver and Bronze. Consumers cannot open these schemas.
ALTER STREAMING TABLE silver.customer_history ALTER COLUMN phone
  SET TAGS ('sensitivity' = 'confidential', 'pii_type' = 'contact');
ALTER STREAMING TABLE silver.customer_history ALTER COLUMN account_balance
  SET TAGS ('sensitivity' = 'confidential', 'pii_type' = 'financial');
ALTER MATERIALIZED VIEW silver.suppliers ALTER COLUMN phone
  SET TAGS ('sensitivity' = 'confidential', 'pii_type' = 'contact');
ALTER MATERIALIZED VIEW silver.suppliers ALTER COLUMN account_balance
  SET TAGS ('sensitivity' = 'confidential', 'pii_type' = 'financial');
ALTER STREAMING TABLE bronze.customer ALTER COLUMN c_phone
  SET TAGS ('sensitivity' = 'confidential', 'pii_type' = 'contact');
ALTER STREAMING TABLE bronze.customer ALTER COLUMN c_acctbal
  SET TAGS ('sensitivity' = 'confidential', 'pii_type' = 'financial');
ALTER STREAMING TABLE bronze.supplier ALTER COLUMN s_phone
  SET TAGS ('sensitivity' = 'confidential', 'pii_type' = 'contact');
ALTER STREAMING TABLE bronze.supplier ALTER COLUMN s_acctbal
  SET TAGS ('sensitivity' = 'confidential', 'pii_type' = 'financial');

-- PART D. Consumers may read Gold only. They get no permission on any other schema.
DECLARE OR REPLACE VARIABLE grant_statement STRING;
SET VAR grant_statement = 'GRANT USE CATALOG ON CATALOG ' || target_catalog || ' TO `t13_consumers`';
EXECUTE IMMEDIATE grant_statement;
GRANT USE SCHEMA  ON SCHEMA gold          TO `t13_consumers`;
GRANT SELECT ON gold.fct_orders      TO `t13_consumers`;
GRANT SELECT ON gold.fct_order_lines TO `t13_consumers`;
GRANT SELECT ON gold.dim_customer    TO `t13_consumers`;
GRANT SELECT ON gold.dim_nation      TO `t13_consumers`;
GRANT SELECT ON gold.dim_part        TO `t13_consumers`;
GRANT SELECT ON gold.dim_supplier    TO `t13_consumers`;
GRANT SELECT ON gold.dim_date        TO `t13_consumers`;
GRANT SELECT ON gold.mv_trading_kpis TO `t13_consumers`;
-- gold.vdp_top_customers is left out on purpose: it lists customers of all regions and has no row filter.
