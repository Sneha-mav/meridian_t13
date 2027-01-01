# Tag-driven masking (ABAC)

Phase 4, step 10 (stretch goal): replace the explicit column masks with a tag-driven, attribute-based access control policy.

## In short

| | Before | After |
|---|---|---|
| How a column is protected | A mask is written on each column | One policy masks every Gold column that has the tag |
| Where the rule is | In the pipeline code, `dimensions.sql` | In two policies on the `gold` schema |
| A new sensitive column | Add a mask to its definition | Add a tag to the column |
| Number of rules | One for each column (3) | One for each kind of data (2) |
| What users see | Masked phone, empty balance | The same |

## Before: explicit masks

Each sensitive column named its own mask function in the pipeline code:

```sql
phone            STRING        MASK ${meridian.catalog}.gov.mask_phone,
account_balance  DECIMAL(18,2) MASK ${meridian.catalog}.gov.mask_balance
```

This worked, but somebody had to remember the mask for every new column. The tags only described the data. They did not protect it.

## After: tag-driven policies

The first task of the job, `setup_governance`, creates two policies. This is the one for contact data:

```sql
CREATE OR REPLACE POLICY mask_contact_columns
ON SCHEMA meridian_t13.gold
COLUMN MASK meridian_t13.gov.mask_phone
TO `account users`
EXCEPT `t13_pii_readers`
FOR TABLES
MATCH COLUMNS has_tag_value('pii_type', 'contact') AS sensitive_column
ON COLUMN sensitive_column;
```

| Policy | Tag it looks for | Function | Columns today |
|---|---|---|---|
| `mask_contact_columns` | `pii_type = contact` | `mask_phone`: shows the last four digits | `dim_customer.phone` |
| `mask_financial_columns` | `pii_type = financial` | `mask_balance`: shows an empty value | `dim_customer.account_balance`, `dim_supplier.account_balance` |

Members of `t13_pii_readers` see the real values. The row filters did not change.

## How I changed it without exposing data

1. Tested one policy in the development catalog.
2. Added both policies to `setup_governance`, so they exist before any data is loaded.
3. Removed the `MASK` clauses from `dimensions.sql`.
4. Ran the job, and checked that both policies exist.
5. Removed the old masks with `ALTER MATERIALIZED VIEW ... ALTER COLUMN ... DROP MASK`.
6. Repeated the steps in production.

Step 5 is needed because deleting the clause from the pipeline code did not remove a mask that was already on the table. During the change, a column had the old mask and the policy at the same time. This works because both use the same function.

## Proof

| Test | Result | Evidence |
|---|---|---|
| Tag removed from `dim_supplier.account_balance` (development) | The real balances became visible | `p4_abac_tag_removed.png` |
| Tag put back | The balances were empty again | `p4_abac_tag_restored.png` |
| Policies on `meridian_t13.gold` | Two column mask policies | `p4_abac_policies.png` |
| Audit of all tagged columns | 11 columns: 3 masked by tag policy, 8 in schemas closed to consumers | `p4_abac_audit.png` |

The first two tests show that the tag controls the protection, because nothing else was changed.

## Decisions and limits

- **Gold only.** A pipeline refresh reads its source tables with the rights of the pipeline owner. The owner is not a PII reader, so a policy on Silver could write masked values into Gold permanently. Silver and Bronze are tagged and closed to consumers.
- **Masks only.** The stretch goal asks to replace masks. The row filter still uses the entitlement table.
- **The tag is now important.** If somebody removes it, the column is visible. The job sets the tags again in every run, and the audit query finds unprotected columns.

## Documentation used

- [Attribute-based access control](https://docs.databricks.com/aws/en/data-governance/unity-catalog/abac/)
- [Create and manage policies](https://docs.databricks.com/aws/en/data-governance/unity-catalog/abac/policies)
- [Requirements and limitations](https://docs.databricks.com/aws/en/data-governance/unity-catalog/abac/requirements)
- [ALTER statements with pipeline tables](https://docs.databricks.com/aws/en/ldp/using-alter-sql)
