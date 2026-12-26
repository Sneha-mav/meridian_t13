-- Phase 4, step 2. The entitlement table, the row filter and the masks.
-- Safe to rerun: your entitlement rows are kept.

USE CATALOG meridian_t13;

-- Who may see which part of the business. Fill ONE of the two key columns per row:
--   region_key filled: the person sees every nation in that region
--   nation_key filled: the person sees that single nation
CREATE TABLE IF NOT EXISTS gov.region_entitlements (
  user_name  STRING NOT NULL COMMENT 'Login name of the person, as returned by current_user().',
  region_key BIGINT          COMMENT 'Gives access to a whole region.',
  nation_key BIGINT          COMMENT 'Gives access to a single nation.'
)
COMMENT 'One row per permission. Read by the row filter on the Gold tables.';

-- Row filter: TRUE means the row is shown, FALSE means it is hidden.
CREATE OR REPLACE FUNCTION gov.region_filter(row_region_key BIGINT, row_nation_key BIGINT)
RETURNS BOOLEAN
COMMENT 'Shows all rows to t13_admins. Shows others only their entitled regions and nations.'
RETURN is_account_group_member('t13_admins')
    OR EXISTS (
         SELECT 1
         FROM meridian_t13.gov.region_entitlements e
         WHERE e.user_name = current_user()
           AND (e.region_key = row_region_key OR e.nation_key = row_nation_key)
       );

-- Partial mask: only the last four digits stay visible.
CREATE OR REPLACE FUNCTION gov.mask_phone(phone STRING)
RETURNS STRING
COMMENT 'Shows the full phone number to t13_pii_readers and the last four digits to others.'
RETURN CASE
  WHEN is_account_group_member('t13_pii_readers') THEN phone
  ELSE concat('**-***-***-', right(phone, 4))
END;

-- Full redaction: the balance disappears.
CREATE OR REPLACE FUNCTION gov.mask_balance(balance DECIMAL(18,2))
RETURNS DECIMAL(18,2)
COMMENT 'Shows the balance to t13_pii_readers and an empty value to others.'
RETURN CASE
  WHEN is_account_group_member('t13_pii_readers') THEN balance
  ELSE CAST(NULL AS DECIMAL(18,2))
END;

SHOW USER FUNCTIONS IN gov;
