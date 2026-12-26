# Bronze layer: one append-only streaming table per entity.
# Rule: keep every row exactly as it arrived. No filtering, no deduplication, no type changes.

from pyspark import pipelines as dp
from pyspark.sql import functions as F

# The default is the project volume.
LANDING_PATH = spark.conf.get("meridian.landing_path", "/Volumes/meridian_t13/landing/raw_files")

# The columns in each file. 
ENTITIES = {
    "orders": ["o_orderkey", "o_custkey", "o_orderstatus", "o_totalprice", "o_orderdate",
               "o_orderpriority", "o_clerk", "o_shippriority", "o_comment"],
    "lineitem": ["l_orderkey", "l_partkey", "l_suppkey", "l_linenumber", "l_quantity", "l_extendedprice",
                 "l_discount", "l_tax", "l_returnflag", "l_linestatus", "l_shipdate", "l_commitdate",
                 "l_receiptdate", "l_shipinstruct", "l_shipmode", "l_comment"],
    "customer": ["c_custkey", "c_name", "c_address", "c_nationkey", "c_phone", "c_acctbal",
                 "c_mktsegment", "c_comment", "effective_date"],
    "nation": ["n_nationkey", "n_name", "n_regionkey", "n_comment"],
    "region": ["r_regionkey", "r_name", "r_comment"],
    "part": ["p_partkey", "p_name", "p_mfgr", "p_brand", "p_type", "p_size", "p_container",
             "p_retailprice", "p_comment"],
    "supplier": ["s_suppkey", "s_name", "s_address", "s_nationkey", "s_phone", "s_acctbal", "s_comment"],
}


def create_bronze_table(entity: str, columns: list) -> None:
    """Define one Bronze streaming table that reads only new files for one entity."""
    schema = ", ".join(f"{c} STRING" for c in columns) + ", _rescued_data STRING"

    @dp.table(
        name=f"bronze.{entity}",
        comment=f"Raw {entity} rows exactly as they arrived in files. Append-only.",
        table_properties={"quality": "bronze"},
    )
    def bronze_table():
        return (
            spark.readStream.format("cloudFiles")
            .option("cloudFiles.format", "json")
            .option("rescuedDataColumn", "_rescued_data")
            .option("pathGlobFilter", "*.json")
            .schema(schema)
            .load(f"{LANDING_PATH}/{entity}/batch_*/")
            .select(
                "*",
                F.col("_metadata.file_path").alias("source_file"),
                F.current_timestamp().alias("ingested_at"),
                F.regexp_extract(F.col("_metadata.file_path"), r"batch_(\d+)", 1).cast("int").alias("batch_number"),
            )
        )


for entity_name, entity_columns in ENTITIES.items():
    create_bronze_table(entity_name, entity_columns)
