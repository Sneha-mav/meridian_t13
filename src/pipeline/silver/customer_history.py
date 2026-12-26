# Silver customer history: one row per version of a customer (SCD Type 2).
# AUTO CDC compares each change with the current version, closes the old one and opens a new one.

from pyspark import pipelines as dp
from pyspark.sql import functions as F
from pyspark.sql import Window


def typed_customers(df):
    """Rename the columns and convert the text to real types."""
    return df.select(
        F.expr("try_cast(c_custkey AS BIGINT)").alias("customer_key"),
        F.trim("c_name").alias("customer_name"),
        F.col("c_address").alias("address"),
        F.expr("try_cast(c_nationkey AS BIGINT)").alias("nation_key"),
        F.trim("c_phone").alias("phone"),
        F.expr("try_cast(c_acctbal AS DECIMAL(18,2))").alias("account_balance"),
        F.trim("c_mktsegment").alias("market_segment"),
        F.col("c_comment").alias("customer_comment"),
        F.expr("try_cast(effective_date AS DATE)").alias("effective_date"),
        "batch_number", "source_file", "ingested_at",
    )


# Step 1. A clean stream of changes. AUTO CDC needs a key and a date for every row.
@dp.temporary_view(name="customer_changes")
@dp.expect_or_drop("customer_key_present", "customer_key IS NOT NULL")
@dp.expect_or_drop("effective_date_valid", "effective_date IS NOT NULL")
def customer_changes():
    changes = typed_customers(spark.readStream.table("bronze.customer"))
    return changes.dropDuplicates(["customer_key", "effective_date"])


# Step 2. The history table. AUTO CDC adds __START_AT and __END_AT.
dp.create_streaming_table(
    name="silver.customer_history",
    comment="One row per version of a customer. The current version has no __END_AT.",
    table_properties={"quality": "silver"},
)

dp.create_auto_cdc_flow(
    target="silver.customer_history",
    source="customer_changes",
    keys=["customer_key"],
    sequence_by="effective_date",
    stored_as_scd_type=2,
    track_history_column_list=["market_segment", "nation_key"],
)


# Step 3. Rejected customer rows, so customers reconcile too.
@dp.materialized_view(
    name="ops.quarantine_customers",
    comment="One row per rejected customer row, with the reason.",
)
def quarantine_customers():
    copies = Window.partitionBy("customer_key", "effective_date").orderBy("batch_number", "source_file")
    return (
        typed_customers(spark.read.table("bronze.customer"))
        .withColumn("copy_number", F.row_number().over(copies))
        .withColumn(
            "reject_reason",
            F.when(F.col("customer_key").isNull(), "missing customer key")
            .when(F.col("effective_date").isNull(), "invalid effective date")
            .when(F.col("copy_number") > 1, "duplicate"),
        )
        .where("reject_reason IS NOT NULL")
        .select("reject_reason", "customer_key", "effective_date", "batch_number", "source_file", "ingested_at")
    )
