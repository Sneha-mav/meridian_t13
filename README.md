# Project Meridian: Meridian Trading

One governed lakehouse for a wholesale order-to-revenue business, built on Databricks Free Edition.

**Status:** complete. Phases 0 to 10 are built, deployed from Git and documented.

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

### Architecture

![Meridian Trading architecture](https://github.com/Sneha-mav/meridian_t13/blob/main/docs/meridian_arch.drawio.png)

Unity Catalog applies tags, row filters and column masks. One job runs the flow, a quality gate checks it, and the operations dashboard watches it.

## 3. Data profile

Measured in the workspace with the profiling queries.

| Table | Rows (Q2) | Repeated or blank keys (Q3) | Blanks in key columns (Q3) |
|---|---|---|---|
| orders | 7,500,000 | 0 | 0 |
| lineitem | 29,999,795 | 0 | 0 |
| customer | 750,000 | 0 | 0 |
| supplier | 50,000 | 0 | 0 |
| part | 1,000,000 | 0 | 0 |
| nation | 25 | not profiled | not profiled |
| region | 5 | not profiled | not profiled |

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

## 5. Platform checks

| Check | Result |
|---|---|
| Groups recognised by `is_account_group_member` | Pass |
| One-to-many metric view gives correct counts | Pass: 255 orders and 1,004 lines |
| Governed tags can be created | Yes |
| Lakeflow Designer available | Yes |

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

## 6. Landing and Bronze

### How it works

1. `src/landing/landing_simulator` writes one batch of JSON files to `landing.raw_files`, one folder per entity and one
   sub-folder per batch, for example `orders/batch_001`.
2. `meridian_t13_pipeline` uses Auto Loader to read only files it has not seen before.
3. Seven append-only streaming tables in the `bronze` schema keep every row exactly as it arrived.

### Landing parameters

| Parameter | Default | Meaning |
|---|---|---|
| `catalog` | `meridian_t13` | Where the volume and the landing log live |
| `batch_number` | `next` | A batch number, or `next` to pick the next one automatically |
| `rows_per_batch` | `550` | Target number of orders in a batch |

### What each batch contains

| Batch | Contents |
|---|---|
| 1 | All dimensions, the first orders and lines, and some lines for batch 2 orders |
| 2 | More orders and lines, 60 customer segment changes, and some lines for batch 3 orders |
| 3 | More orders and lines, 60 customer segment changes, and some lines for batch 4 orders |

Every batch also carries bad copies of good rows, added on purpose, so that Silver can be tested:

| Added per batch | Orders | Order lines |
|---|---|---|
| Blank key | 3 | 5 |
| Exact duplicate | 3 | 5 |
| Invalid value | 6 (impossible date, negative price) | 10 (150% discount, negative quantity) |

### Bronze rules

- All business columns stay as text. Nothing is filtered, deduplicated or renamed.
- Every row stores `source_file`, `ingested_at` and `batch_number`.
- Unexpected file content goes to `_rescued_data` instead of being lost.

### Proof

| Check | Result |
|---|---|
| Bronze row counts match `ops.landing_log` for every entity and batch | Pass |
| Each batch was loaded by its own pipeline update | Pass |
| A rerun with no new files adds no rows | Pass |
| Order lines waiting for their order after batch 3 | 107, all from batch 3 |



## 7. Silver contract

### Promises that Silver makes

| Topic | Rule |
|---|---|
| Naming | Business names in lower case with underscores, for example `o_orderdate` becomes `order_date` |
| Types | Keys are `BIGINT`, money and rates are `DECIMAL(18,2)`, dates are `DATE` |
| Conversion | `try_cast` turns unreadable text into NULL, and a rule then rejects the row |
| Uniqueness | One row per business key. If a key arrives twice, the newest valid row wins |
| History | Customers keep every version (SCD Type 2). Parts, suppliers, nations and regions keep the current row (Type 1) |
| Rejected rows | Never lost. They go to an `ops.quarantine_...` table with a reason |
| Early lines | Valid lines without an order wait in `ops.held_lineitem` and move to Silver when the order arrives |

### Quality rules for orders

| Rule | Condition | Action | Why this action |
|---|---|---|---|
| `order_key_present` | Order key is not blank | Drop the row | Without a key, the order cannot be identified |
| `customer_key_present` | Customer key is not blank | Drop the row | Revenue could not be linked to a segment or region |
| `order_date_valid` | Order date is a real date | Drop the row | The date decides the month and the customer version |
| `total_price_valid` | Total price is zero or more | Drop the row | A negative order total is not a valid sale |
| `not_a_duplicate` | First copy of a valid row | Drop the row | Counting it twice would inflate order count |
| `order_status_known` | Status is O, F or P | Keep and record | A new status is unusual but does not change any KPI |
| `batch_number_present` | Batch number is not blank | Fail the update | It means the loading code is broken, not the data |

### Quality rules for order lines

| Rule | Condition | Action | Why this action |
|---|---|---|---|
| `line_key_present` | Order key and line number are not blank | Drop the row | The line cannot be identified |
| `quantity_valid` | Quantity is above zero | Drop the row | A sale cannot have a negative quantity |
| `price_valid` | Price is zero or more | Drop the row | It would make revenue wrong |
| `discount_valid` | Discount is between 0 and 1 | Drop the row | 1.50 would mean a 150% discount and negative revenue |
| `dates_valid` | Ship, commit and receipt dates are real dates | Drop the row | Delivery KPIs need all three |
| `not_a_duplicate` | First copy of a valid row | Drop the row | It would count revenue twice |
| `order_has_arrived` | The order exists in Silver | Hold the row | The line is correct, only early |
| `return_flag_known` | Return flag is R, A or N | Keep and record | A new flag needs a look, but revenue is still right |
| `batch_number_present` | Batch number is not blank | Fail the update | It means the loading code is broken, not the data |

### Reconciliation

- Bronze orders = Silver orders + quarantined orders
- Bronze lines = Silver lines + quarantined lines + held lines
- Bronze customer rows = customer versions + quarantined customer rows



## 8. Visual data prep

**Question:** who are the top ten customers in each market segment, using the segment they had when they ordered?

**Output:** `gold.vdp_top_customers`, one row per market segment and customer.

| Step | Operator | What it does |
|---|---|---|
| 1 | Source (three times) | Reads Silver orders, customer history and order lines |
| 2 | Join | Matches each order to all versions of its customer |
| 3 | Prepare | Marks the version that was valid on the order date |
| 4 | Filter | Keeps only that version, so each order appears once |
| 5 | Join | Adds the order lines |
| 6 | Prepare | Calculates line revenue as price x (1 - discount) |
| 7 | Aggregate | Adds up revenue and counts orders per segment and customer |
| 8 | Multi-Row Formula | Ranks customers inside each segment |
| 9 | Filter | Keeps ranks up to the parameter `top_n` (10 by default) |
| 10 | Output | Overwrites the Gold table, so a rerun never adds duplicates |

A customer who changed segment can appear in more than one segment. This is correct, because each sale stays with the segment it belonged to on the order date.



## 9. Gold model

| Table | Grain | Purpose |
|---|---|---|
| `fct_orders` | One row per order | Counts orders |
| `fct_order_lines` | One row per order line | Holds revenue, discount, delivery and returns |
| `dim_customer` | One row per customer version | Segment and contact details, with history |
| `dim_nation` | One row per nation | Nation and region, used for row security |
| `dim_part` | One row per part | Product details |
| `dim_supplier` | One row per supplier | Supplier details |
| `dim_date` | One row per day | Months, quarters and years |

### Star schema

![Gold star schema: two facts and five dimensions](https://github.com/Sneha-mav/meridian_t13/blob/main/docs/Datamodel_meridian.drawio.png)


## 10. KPI definitions

All KPIs are defined once, in the metric view `gold.mv_trading_kpis`.

| KPI | Definition | Grain |
|---|---|---|
| Net revenue | Sum of price x (1 - discount), before tax | Order line |
| Order count | Number of orders | Order |
| Average order value | Net revenue / order count | Both |
| Average delivery days | Sum of days from order to receipt / number of lines | Order line |
| Late delivery rate | Lines received after the promised date / all lines | Order line |
| Return rate | Lines with return flag R / all lines | Order line |
| Discount given | Sum of price x discount | Order line |

The metric view starts from orders and joins order lines as `one_to_many`. Each side is added up separately, so an order with five lines counts once.

Limitation: this metric view cannot be sliced by part or supplier, because those belong to order lines. Use `fct_order_lines` for that.

## 11. Security model

### Who sees what

| Person | Rows | Phone and balances | Schemas |
|---|---|---|---|
| Member of `t13_admins` | All regions | Masked | All |
| Person with a region entitlement | Every nation in that region | Masked | Gold only |
| Person with a nation entitlement | That nation only | Masked | Gold only |
| Person with no entitlement | No rows in the facts and `dim_customer` | Masked | Gold only |
| Also a member of `t13_pii_readers` | No change | Visible | No change |

Consumers get their Gold access through the group `t13_consumers`. Rows and sensitive columns are controlled separately, so an admin does not see phone numbers automatically.

### Controls

| Control | Where | Rule |
|---|---|---|
| Row filter `gov.region_filter` | `fct_orders`, `fct_order_lines`, `dim_customer` | Reads `gov.region_entitlements`: a whole region or a single nation |
| Tag policy `mask_contact_columns` with `gov.mask_phone` | Every Gold column tagged `pii_type = contact`: `dim_customer.phone` | Partial: shows the last four digits |
| Tag policy `mask_financial_columns` with `gov.mask_balance` | Every Gold column tagged `pii_type = financial`: `dim_customer.account_balance`, `dim_supplier.account_balance` | Full: shows an empty value |
| Governed tags | All schemas and all sensitive columns | `sensitivity`, `pii_type`, `medallion_layer` |

### Decisions

- Row filters are written in the pipeline code, because the pipeline owns these tables.
- Masks are tag-driven (attribute-based access control, the stretch goal). Two policies on the `gold` schema mask every column that has the tag, so a new sensitive column needs only a tag. They replaced the explicit masks in the pipeline code. Details and proof: [docs/abac_policies.md](docs/abac_policies.md).
- The policies cover only `gold`. They are created in the first task of the job, before any data is loaded.
- Limitation: protection now depends on the tag. The job sets the tags again in every run.
- The pipeline applies filters and masks with the rights of its owner. Gold is therefore built from Silver only, never from a filtered Gold table.
- Silver and Bronze have tags but no masks. A mask in Silver could write masked values into Gold for ever. These schemas are closed to consumers instead.
- `gold.vdp_top_customers` lists customers of all regions and has no row filter, so consumers have no access to it.
- Limitation: time travel does not work on tables with a row filter or mask. I show time travel on Bronze.

## 12. Deployment and orchestration

One Declarative Automation Bundle deploys the project, and one job runs it.

```text
databricks bundle validate --strict -t dev
databricks bundle deploy -t dev
databricks bundle run meridian_job -t dev
```


### Targets

| | `dev` | `prod` |
|---|---|---|
| Catalog | `meridian_t13_dev` | `meridian_t13` |
| Git branch | `dev` | `main` only |



### Job `meridian_t13_job`


| Parameter | Default | Meaning |
|---|---|---|
| `catalog` | Catalog of the target | Where the job reads and writes |
| `batch_number` | `next` | A batch number, or `next` for the next batch |
| `min_fact_rows` | `1` | Smallest number of rows accepted in each fact table |
| `top_n` | `10` | Customers per segment in the visual data prep |



### Decisions

- Existing schemas, the volume and the pipeline were **bound** to the `prod` target. Recreating them would have lost Bronze history, and referencing them would have left them outside the bundle.
- `prevent_destroy` protects these objects in `prod`.
- The metric view has no bundle resource type, so a SQL task creates it.
- The gate does not retry, because a failed check does not fix itself.


## 13. Business dashboard and saved queries

| Item | Where | Notes |
|---|---|---|
| Dashboard `Meridian Trading` | `src/dashboards/meridian_trading.lvdash.json` | Deployed by the bundle, prod only |
| `monthly_kpis_by_region` | `src/queries` | Metric view; text and date parameters |
| `large_orders_by_segment` | `src/queries` | Text, date and decimal parameters |
| `late_deliveries_by_supplier_nation` | `src/queries` | Date and integer parameters |

The metric view is the main dataset, so every rate is calculated again for each filter. 

**Publishing decision:** the dashboard is published with individual data permissions (`embed_credentials: false`).

## 14. Operations dashboard

`Meridian Operations` shows whether the platform is healthy. It has two pages, **Run health** and **Cost and usage**.

| Question | Source |
|---|---|
| Did the last run succeed? | `system.lakeflow.jobs`, `system.lakeflow.job_run_timeline` |
| Which task is slowest, and which one failed? | `system.lakeflow.job_task_run_timeline` |
| How long do pipeline updates take? | `system.lakeflow.pipelines`, `system.lakeflow.pipeline_update_timeline` |
| What consumes compute? | `system.billing.usage` |
| Which queries are slow? | `system.query.history` |
| Is data quality getting worse? | `ops.quality_results` and the pipeline event log |
| Where does Gold data come from? | `system.access.table_lineage` |


## 15. Genie Agent

`Meridian Trading Assistant` answers questions in plain English. It reads the metric view and four Gold tables. Bronze and Silver are not attached.


## 16. Power BI report

One report page reads the Gold star schema through the SQL warehouse: `fct_orders`, `fct_order_lines`, `dim_nation`, `dim_customer` and `dim_date`.

| Decision | Choice | Reason |
|---|---|---|
| Storage mode | DirectQuery | The table data stays in Databricks, so the row filter and the masks apply at each query. The page has few visuals and the data is small, so a 2X-Small warehouse is enough. |
| Sign-in | OAuth | Nothing secret has to be created, stored or revoked. |
| KPIs | Rebuilt in DAX | The connector cannot read a metric view as a normal table. The seven measures are reconciled with `gold.mv_trading_kpis`. |

| DAX measure | Definition |
|---|---|
| Net Revenue | `SUM(fct_order_lines[net_amount])` |
| Order Count | `COUNTROWS(fct_orders)` |
| Average Order Value | `DIVIDE([Net Revenue], [Order Count])` |
| Average Delivery Days | `DIVIDE(SUM(fct_order_lines[delivery_days]), [Line Count])` |
| Late Delivery Rate | Late lines divided by all lines |
| Return Rate | Returned lines divided by all lines |
| Discount Given | `SUM(fct_order_lines[discount_amount])` |

## 17. Production run

The schedule was switched on for one run with `databricks bundle deploy -t prod --var="schedule_status=UNPAUSED"`. The value in Git stays `PAUSED`, so a normal deploy always switches it off and protects the daily quota.

## 18. Known limitations and next steps

| Limitation | Possible improvement |
|---|---|
| The data is a sample of about 4,400 orders from 1993 and 1994 | Load more customers and years on a paid workspace |
| Bad rows and customer changes are simulated | Connect a real source system |
| Security was tested by one person who changed their own groups | Test with separate user accounts |
| Row filters are still attached table by table | Move them to tag-driven policies, like the masks |
| Power BI rebuilds the KPIs in DAX, so there are two definitions to keep equal | Read the metric view directly when the connector supports it |
| Development and production share one workspace | Use a separate workspace for production |

## 19. Deviations from the brief

| Brief says | What I did | Why |
|---|---|---|
| Lakeflow Designer is in public preview | Treated it as generally available | Released on 16 June 2026 according to the Databricks release notes |
| Two groups | A third group, `t13_consumers` | Gives consumers access to Gold without naming single users |
| One pipeline run builds all layers | A second task, `refresh_gold`, runs after it | Gold once finished before Silver in the same update. Bronze to Gold in one update was also shown |
| Every column tagged as sensitive has a mask | The three Gold columns are masked. The eight Silver and Bronze columns are tagged, and their schemas are closed to consumers | The pipeline reads Silver with my rights, and I am not a PII reader. A mask there could write masked values into Gold |
| Delta history and time travel | Shown on Bronze | Time travel does not work on tables with a row filter or mask |
| Dashboards in the bundle | Deployed to `prod` only | Their queries read the production catalog |
| Four to six measures | Seven measures | The package lists seven KPIs, so all seven are in the metric view |

## 20. Documentation used

- [Free Edition limitations](https://docs.databricks.com/aws/en/getting-started/free-edition-limitations)
- [System tables](https://docs.databricks.com/aws/en/admin/system-tables/)
- [Manage groups](https://docs.databricks.com/aws/en/admin/users-groups/manage-groups)
- [Connect a Git provider](https://docs.databricks.com/aws/en/repos/get-access-tokens-from-git-provider)
- [Auto Loader patterns](https://docs.databricks.com/aws/en/ingestion/cloud-object-storage/auto-loader/patterns)
- [Table history and time travel](https://docs.databricks.com/aws/en/tables/history)
- [Lakeflow Pipelines Editor](https://docs.databricks.com/aws/en/ldp/multi-file-editor)
- [Pipeline expectations](https://docs.databricks.com/aws/en/ldp/expectations)
- [Expectation patterns](https://docs.databricks.com/aws/en/ldp/expectation-patterns)
- [AUTO CDC](https://docs.databricks.com/aws/en/ldp/cdc)
- [event_log function](https://docs.databricks.com/aws/en/sql/language-manual/functions/event_log)
- [Lakeflow Designer operators](https://docs.databricks.com/aws/en/designer/built-in-operators)
- [Lakeflow Designer parameters](https://docs.databricks.com/aws/en/designer/parameters)
- [Move a visual data prep to production](https://docs.databricks.com/aws/en/designer/production)
- [Joins in metric views](https://docs.databricks.com/aws/en/uc-semantics/metric-views/joins)
- [Metric view YAML reference](https://docs.databricks.com/aws/en/uc-semantics/metric-views/yaml-reference)
- [Row filters and column masks](https://docs.databricks.com/aws/en/tables/row-and-column-filters)
- [Governed tags](https://docs.databricks.com/aws/en/admin/governed-tags/)
- [Unity Catalog with pipelines](https://learn.microsoft.com/en-us/azure/databricks/ldp/unity-catalog)
- [Bundle deployment modes](https://docs.databricks.com/aws/en/dev-tools/bundles/deployment-modes)
- [Bundle commands, including bind](https://docs.databricks.com/aws/en/dev-tools/cli/bundle-commands)
- [Repair job failures](https://docs.databricks.com/aws/en/jobs/repair-job-failures)
- [Dynamic value references](https://docs.databricks.com/aws/en/jobs/dynamic-value-references)
- [Share a dashboard](https://docs.databricks.com/aws/en/dashboards/share/share)
- [Dashboard parameters](https://docs.databricks.com/aws/en/dashboards/manage/filters/parameters)
- [Jobs system tables](https://docs.databricks.com/aws/en/admin/system-tables/jobs)
- [Billing system table](https://docs.databricks.com/aws/en/admin/system-tables/billing)
- [Query history system table](https://docs.databricks.com/aws/en/admin/system-tables/query-history)
- [Lineage system tables](https://docs.databricks.com/aws/en/admin/system-tables/lineage)
- [Set up a Genie Agent](https://docs.databricks.com/aws/en/genie-agents/set-up)
- [Improve Genie quality](https://docs.databricks.com/aws/en/genie-agents/tune-quality)
- [Monitor a Genie Agent](https://docs.databricks.com/aws/en/genie-agents/monitor)
- [Power BI Desktop and Databricks](https://docs.databricks.com/aws/en/partners/bi/power-bi/desktop)
- [Metric views in BI tools](https://docs.databricks.com/aws/en/partners/bi/bi-metric-view)
- [DirectQuery in Power BI](https://learn.microsoft.com/en-us/power-bi/connect-data/desktop-directquery-about)
- [Bundle variables](https://docs.databricks.com/aws/en/dev-tools/bundles/variables)
- [Attribute-based access control](https://docs.databricks.com/aws/en/data-governance/unity-catalog/abac/)
- [Create ABAC policies](https://docs.databricks.com/aws/en/data-governance/unity-catalog/abac/policies)
- [ABAC requirements and limits](https://docs.databricks.com/aws/en/data-governance/unity-catalog/abac/requirements)
