# Project Meridian: Meridian Trading (trainee 13)

One governed lakehouse for a wholesale order-to-revenue business, built on Databricks Free Edition.

**Status:** Phase 0 (explore and plan)

## 1. Business problem

Every team at Meridian Trading keeps its own copy of the data, so reports disagree, bad rows go unnoticed and
sensitive columns are exposed. This project builds one trusted, governed source for order and revenue KPIs.

## 2. Assignment

| Item | Value |
|---|---|
| Package | 02, Meridian Trading |
| Source | `samples.tpch`: orders, lineitem, customer, nation, region, part, supplier |
| Catalog | `meridian_t13` |
| Groups | `t13_admins` (all rows), `t13_pii_readers` (unmasked columns) |

## 3. Data profile

| Table | Rows (Q2) | Repeated or blank keys (Q3) | Blanks in key columns (Q3) |
|---|---|---|---|
| orders | 7,500,000 | 0 | 0 |
| lineitem | 29,999,795 | 0 | 0 |
| customer | 750,000 | 0 | 0 |
| supplier | 50,000 | 0 | 0 |
| part | 1,000,000 | 0 | 0 |
| nation | 25 | not profiled | not profiled |
| region | 5 | not profiled | not profiled |


### Findings

| Finding | Result |
|---|---|
| First and last order year (Q4) | 1992 to 1998 |
| Return rate in 1993, 1994 and 1996 (Q4) | 50%, 50% and 0% |
| Late-delivery rate in 1993 and 1994 (Q4) | 63.2% and 63.3% (comes from how the benchmark generates dates) |
| Money and quantity columns (Q1) | `decimal(18,2)` |
| Regions and nations (Q5) | 5 regions, 5 nations each |
| Market segments (Q6) | AUTOMOBILE, BUILDING, FURNITURE, HOUSEHOLD, MACHINERY; about 150,000 customers each |
| Lowest customer balance (Q7) | -999.99 (68,166 customers are negative, so negative is valid) |
| Project slice: customers, orders, lines (Q8) | 1,469 customers (945 with orders), 4,402 orders, 17,606 lines, all 25 nations |

## 4. Design note

### Entities and grain

| Entity | Type | One row is |
|---|---|---|
| orders | Fact | One order |
| lineitem | Fact | One line of one order (`l_orderkey` + `l_linenumber`) |
| customer | Dimension, SCD Type 2 | One version of one customer |
| part, supplier | Dimension, SCD Type 1 | One part, one supplier |
| nation, region | Dimension, SCD Type 1 | One nation, one region |

### Main choices

| Choice | Decision | Reason |
|---|---|---|
| Date range | Orders from 1993 and 1994 | The return rate drops to zero in later years, so the KPI would be empty |
| Sample | About 1,500 customers and all their orders in range | Keeps customers with several orders, and stays inside the quota |
| Row-filter dimension | Customer region, with nations inside it | Required by the package |
| Sensitive columns | `c_phone`, `c_acctbal`, `s_acctbal` | Required by the package |
| Customer changes | Landing notebook adds segment changes and an effective date | The source has no change history |

### KPIs 

| KPI | Definition |
|---|---|
| Net revenue | Sum of `l_extendedprice * (1 - l_discount)`, before tax |
| Order count | Number of orders |
| Average order value | Net revenue / order count |
| Delivery days | Average days from order date to receipt date, per line |
| Late-delivery rate | Lines received after the committed date / all lines |
| Return rate | Lines with return flag `R` / all lines |
| Discount given | Sum of `l_extendedprice * l_discount` |


| System table | Readable? |
|---|---|
| `system.lakeflow.jobs` | Yes |
| `system.lakeflow.job_run_timeline` | Yes |
| `system.lakeflow.job_task_run_timeline` | Yes |
| `system.lakeflow.pipelines` | Yes |
| `system.lakeflow.pipeline_update_timeline` | Yes |
| `system.billing.usage` | Yes |
| `system.query.history` | Yes |
| `system.access.table_lineage` | Yes |
| `system.access.column_lineage` | Yes |



## Documentation used

- [Free Edition limitations](https://docs.databricks.com/aws/en/getting-started/free-edition-limitations)
- [Joins in metric views](https://docs.databricks.com/aws/en/uc-semantics/metric-views/joins)
- [System tables](https://docs.databricks.com/aws/en/admin/system-tables/)
- [Manage groups](https://docs.databricks.com/aws/en/admin/users-groups/manage-groups)
- [Connect a Git provider](https://docs.databricks.com/aws/en/repos/get-access-tokens-from-git-provider)