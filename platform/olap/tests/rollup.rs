//! Exact rollup behaviour over Arrow IPC and Parquet inputs: grouping, sums and guards.
use std::sync::Arc;

use arrow::array::{ArrayRef, Decimal128Array, Float64Array, Int64Array, RecordBatch, StringArray};
use arrow::datatypes::{DataType, Field, Schema, SchemaRef};
use erp_sdk_olap::{
    ArrowRollupPlan, InputLimits, OlapError, execute_olap_query, format_decimal128_exact,
    read_arrow_ipc_stream, read_parquet_bytes_with_limits, rollup_batches, write_arrow_ipc_stream,
    write_parquet_zstd_bytes,
};

type TestResult = Result<(), Box<dyn std::error::Error>>;

fn ledger() -> Result<(SchemaRef, RecordBatch), Box<dyn std::error::Error>> {
    let schema: SchemaRef = Arc::new(Schema::new(vec![
        Field::new("account", DataType::Utf8, true),
        Field::new("amount", DataType::Int64, true),
        Field::new("vat", DataType::Decimal128(38, 2), true),
    ]));
    let account: ArrayRef = Arc::new(StringArray::from(vec![
        Some("A"),
        None,
        Some(""),
        Some("A"),
        None,
    ]));
    let amount: ArrayRef = Arc::new(Int64Array::from(vec![
        Some(100),
        Some(7),
        Some(5),
        None,
        Some(-2),
    ]));
    let vat: ArrayRef = Arc::new(
        Decimal128Array::from(vec![Some(1_050), None, Some(1), Some(-50), Some(3)])
            .with_precision_and_scale(38, 2)?,
    );
    let batch = RecordBatch::try_new(Arc::clone(&schema), vec![account, amount, vat])?;
    Ok((schema, batch))
}

fn plan(group_by: &[&str], sum_columns: &[&str]) -> ArrowRollupPlan {
    ArrowRollupPlan {
        group_by: group_by.iter().map(|c| (*c).to_owned()).collect(),
        sum_columns: sum_columns.iter().map(|c| (*c).to_owned()).collect(),
    }
}

#[test]
fn grouped_rollup_keeps_null_and_empty_keys_apart() -> TestResult {
    let (schema, batch) = ledger()?;
    let out = rollup_batches(&schema, &[batch], &plan(&["account"], &["amount", "vat"]))?;
    assert_eq!((out.total_rows, out.group_count), (5, 3));
    let keys: Vec<Option<&str>> = out
        .groups
        .iter()
        .map(|g| g.keys["account"].as_deref())
        .collect();
    assert_eq!(keys, [None, Some(""), Some("A")]);
    let null_group = &out.groups[0];
    assert_eq!(
        (null_group.sums_i64["amount"], null_group.row_count),
        (5, 2)
    );
    assert_eq!(null_group.sums_decimal["vat"], "0.03");
    let a_group = &out.groups[2];
    assert_eq!((a_group.sums_i64["amount"], a_group.row_count), (100, 2));
    assert_eq!(a_group.sums_decimal["vat"], "10.00");

    let (out_schema, out_batches) = read_arrow_ipc_stream(&out.output_arrow_ipc)?;
    let names: Vec<&str> = out_schema
        .fields()
        .iter()
        .map(|f| f.name().as_str())
        .collect();
    assert_eq!(names, ["account", "amount", "vat", "row_count"]);
    assert_eq!(
        out_batches.iter().map(RecordBatch::num_rows).sum::<usize>(),
        3
    );
    Ok(())
}

#[test]
fn grand_total_always_yields_one_row() -> TestResult {
    let (schema, batch) = ledger()?;
    let total = rollup_batches(&schema, &[batch], &plan(&[], &["amount", "vat"]))?;
    assert_eq!(total.group_count, 1);
    assert_eq!(total.groups[0].sums_i64["amount"], 110);
    assert_eq!(total.groups[0].sums_decimal["vat"], "10.04");

    let empty = rollup_batches(&schema, &[], &plan(&[], &["amount", "vat"]))?;
    assert_eq!((empty.total_rows, empty.group_count), (0, 1));
    assert_eq!(empty.groups[0].sums_i64["amount"], 0);
    assert_eq!(empty.groups[0].sums_decimal["vat"], "0.00");
    assert_eq!(empty.groups[0].row_count, 0);

    let zero_row_batch = RecordBatch::new_empty(Arc::clone(&schema));
    let from_empty_batch =
        rollup_batches(&schema, &[zero_row_batch], &plan(&[], &["amount", "vat"]))?;
    assert_eq!(from_empty_batch.groups, empty.groups);
    Ok(())
}

#[test]
fn arrow_ipc_and_parquet_inputs_produce_identical_jcs() -> TestResult {
    let (schema, batch) = ledger()?;
    let batches = [batch];
    let plan_jcs =
        br#"{"group_by":["account"],"kind":"arrow_rollup","sum_columns":["amount","vat"]}"#;
    let ipc = execute_olap_query(plan_jcs, &write_arrow_ipc_stream(&schema, &batches)?)?;
    let parquet = execute_olap_query(plan_jcs, &write_parquet_zstd_bytes(&schema, &batches)?)?;
    assert_eq!(ipc.result_jcs, parquet.result_jcs);
    assert_eq!(ipc.row_count, 3);
    assert!(ipc.result_jcs.contains(r#""sums_decimal":{"vat":"10.00"}"#));
    Ok(())
}

#[test]
fn rejects_floats_overflow_and_ambiguous_plans() -> TestResult {
    let float_schema: SchemaRef = Arc::new(Schema::new(vec![
        Field::new("amount", DataType::Int64, false),
        Field::new("ratio", DataType::Float64, false),
    ]));
    let float_batch = RecordBatch::try_new(
        Arc::clone(&float_schema),
        vec![
            Arc::new(Int64Array::from(vec![1])),
            Arc::new(Float64Array::from(vec![0.5])),
        ],
    )?;
    assert!(matches!(
        rollup_batches(&float_schema, &[float_batch], &plan(&[], &["amount"])),
        Err(OlapError::FloatColumnForbidden(_))
    ));

    let schema: SchemaRef = Arc::new(Schema::new(vec![Field::new(
        "amount",
        DataType::Int64,
        false,
    )]));
    let big = RecordBatch::try_new(
        Arc::clone(&schema),
        vec![Arc::new(Int64Array::from(vec![i64::MAX, 1]))],
    )?;
    assert!(matches!(
        rollup_batches(&schema, &[big], &plan(&[], &["amount"])),
        Err(OlapError::NumericOverflow(_))
    ));

    let (ledger_schema, ledger_batch) = ledger()?;
    for bad in [
        plan(&[], &["amount", "amount"]),
        plan(&["account"], &["account"]),
        plan(&["row_count"], &["amount"]),
        plan(&["account"], &[]),
    ] {
        assert!(matches!(
            rollup_batches(&ledger_schema, std::slice::from_ref(&ledger_batch), &bad),
            Err(OlapError::InvalidInput(_))
        ));
    }
    Ok(())
}

#[test]
fn parquet_limits_apply_to_declared_rows() -> TestResult {
    let (schema, batch) = ledger()?;
    let bytes = write_parquet_zstd_bytes(&schema, &[batch])?;
    let tight = InputLimits {
        max_rows: 4,
        ..InputLimits::DEFAULT
    };
    assert!(matches!(
        read_parquet_bytes_with_limits(&bytes, tight),
        Err(OlapError::InputTooLarge(_))
    ));
    let (_, batches) = read_parquet_bytes_with_limits(&bytes, InputLimits::DEFAULT)?;
    assert_eq!(batches.iter().map(RecordBatch::num_rows).sum::<usize>(), 5);
    Ok(())
}

#[test]
fn decimal_formatting_is_exact_beyond_96_bits() {
    assert_eq!(format_decimal128_exact(-5, 2), "-0.05");
    let wide = 12_345_678_901_234_567_890_123_456_789_012_345_678_i128;
    assert_eq!(
        format_decimal128_exact(wide, 2),
        "123456789012345678901234567890123456.78"
    );
    assert_eq!(
        format_decimal128_exact(-wide, 2),
        "-123456789012345678901234567890123456.78"
    );
}
