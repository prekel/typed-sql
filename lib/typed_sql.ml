open! Base
module Identifier = Typed_sql_private.Identifier
module Date = Typed_sql_private.Date
module Uuid = Typed_sql_private.Uuid
module Decimal = Typed_sql_private.Decimal
module Local_timestamp = Typed_sql_private.Local_timestamp
module Interval = Typed_sql_private.Interval
module Pg_array = Typed_sql_private.Pg_array
module Db_type = Typed_sql_private.Db_type

module Epoch = struct
  include Typed_sql_private.Epoch

  module Timestamptz = struct
    type t = int64

    let db_type =
      Db_type.map
        ~name:"epoch us (timestamptz)"
        ~encode:of_microseconds
        ~decode:to_microseconds
        Db_type.timestamp
    ;;
  end

  module Local_utc = struct
    type t = int64

    let db_type =
      Db_type.map
        ~name:"epoch us (local UTC)"
        ~encode:local_utc_of_microseconds
        ~decode:microseconds_of_local_utc
        Db_type.Postgresql.local_timestamp
    ;;
  end
end

module Table = Typed_sql_private.Table
module Column = Typed_sql_private.Column
module Table_ref = Typed_sql_private.Table_ref
module Nullable_table_ref = Typed_sql_private.Nullable_table_ref
module Column_filter = Typed_sql_private.Column_filter
module Condition = Typed_sql_private.Condition
module Expr = Typed_sql_private.Expr
module Optional_parameter = Typed_sql_private.Optional_parameter
module Scalar_query = Typed_sql_private.Scalar_query
module Pagination_parameter = Typed_sql_private.Pagination_parameter
module Aggregate_order = Typed_sql_private.Aggregate_order

module Infix = struct
  include Expr.Infix
  include Condition.Infix
end

module Projection = Typed_sql_private.Projection
module Aggregate_projection = Typed_sql_private.Aggregate_projection
module Cardinality = Typed_sql_private.Cardinality
module Query = Typed_sql_private.Query
module Result_query = Typed_sql_private.Result_query
module Command = Typed_sql_private.Command
module Raw_sql = Typed_sql_private.Raw_sql
module Derived_table = Typed_sql_private.Derived_table
module Values = Typed_sql_private.Values
module Cte = Typed_sql_private.Cte
module Assignment = Typed_sql_private.Assignment
module Insert = Typed_sql_private.Insert
module Update = Typed_sql_private.Update
module Delete = Typed_sql_private.Delete
module Merge = Typed_sql_private.Merge
module Dialect = Typed_sql_private.Dialect

type 'supports sql_dialect = 'supports Dialect.Selected.t =
  | Postgresql : [> `Postgresql ] sql_dialect
  | Sqlite : [> `Sqlite ] sql_dialect

module Statement = Typed_sql_private.Statement
module Parameters = Typed_sql_private.Parameters

module Postgresql = struct
  module Expr = struct
    let equals_any = Typed_sql_private.Postgresql.Expr.equals_any
    let equals_any_list = Typed_sql_private.Postgresql.Expr.equals_any_list
  end

  let string_agg = Typed_sql_private.Postgresql.string_agg
  let string_agg_nullable = Typed_sql_private.Postgresql.string_agg_nullable

  module Numeric = struct
    let avg_int = Typed_sql_private.Expr.avg_int_numeric
    let avg_int_nullable = Typed_sql_private.Expr.avg_int_numeric_nullable
    let avg_int64 = Typed_sql_private.Expr.avg_int64_numeric
    let avg_int64_nullable = Typed_sql_private.Expr.avg_int64_numeric_nullable
    let avg_numeric = Typed_sql_private.Expr.avg_numeric
    let avg_numeric_nullable = Typed_sql_private.Expr.avg_numeric_nullable
    let cast_int_to_numeric = Typed_sql_private.Expr.cast_int_to_numeric
    let cast_int_to_numeric_nullable = Typed_sql_private.Expr.cast_int_to_numeric_nullable
    let cast_int64_to_numeric = Typed_sql_private.Expr.cast_int64_to_numeric

    let cast_int64_to_numeric_nullable =
      Typed_sql_private.Expr.cast_int64_to_numeric_nullable
    ;;

    let cast_float_to_numeric = Typed_sql_private.Expr.cast_float_to_numeric

    let cast_float_to_numeric_nullable =
      Typed_sql_private.Expr.cast_float_to_numeric_nullable
    ;;

    let cast_numeric_to_int = Typed_sql_private.Expr.cast_numeric_to_int
    let cast_numeric_to_int_nullable = Typed_sql_private.Expr.cast_numeric_to_int_nullable
    let cast_numeric_to_int64 = Typed_sql_private.Expr.cast_numeric_to_int64

    let cast_numeric_to_int64_nullable =
      Typed_sql_private.Expr.cast_numeric_to_int64_nullable
    ;;

    let cast_numeric_to_float = Typed_sql_private.Expr.cast_numeric_to_float

    let cast_numeric_to_float_nullable =
      Typed_sql_private.Expr.cast_numeric_to_float_nullable
    ;;

    let sum_int64 = Typed_sql_private.Expr.sum_int64
    let sum_int64_nullable = Typed_sql_private.Expr.sum_int64_nullable
    let sum_numeric = Typed_sql_private.Expr.sum_numeric
    let sum_numeric_nullable = Typed_sql_private.Expr.sum_numeric_nullable
    let min_numeric = Typed_sql_private.Expr.min_numeric
    let max_numeric = Typed_sql_private.Expr.max_numeric
    let min_numeric_nullable = Typed_sql_private.Expr.min_numeric_nullable
    let max_numeric_nullable = Typed_sql_private.Expr.max_numeric_nullable
  end

  module Numeric_projection = struct
    let avg_int = Typed_sql_private.Aggregate_projection.avg_int_numeric
    let avg_int_nullable = Typed_sql_private.Aggregate_projection.avg_int_numeric_nullable
    let avg_int64 = Typed_sql_private.Aggregate_projection.avg_int64_numeric

    let avg_int64_nullable =
      Typed_sql_private.Aggregate_projection.avg_int64_numeric_nullable
    ;;

    let avg_numeric = Typed_sql_private.Aggregate_projection.avg_numeric
    let avg_numeric_nullable = Typed_sql_private.Aggregate_projection.avg_numeric_nullable
    let sum_int64 = Typed_sql_private.Aggregate_projection.sum_int64
    let sum_int64_nullable = Typed_sql_private.Aggregate_projection.sum_int64_nullable
    let sum_numeric = Typed_sql_private.Aggregate_projection.sum_numeric
    let sum_numeric_nullable = Typed_sql_private.Aggregate_projection.sum_numeric_nullable
    let min_numeric = Typed_sql_private.Aggregate_projection.min_numeric
    let max_numeric = Typed_sql_private.Aggregate_projection.max_numeric
    let min_numeric_nullable = Typed_sql_private.Aggregate_projection.min_numeric_nullable
    let max_numeric_nullable = Typed_sql_private.Aggregate_projection.max_numeric_nullable
  end

  module Query = struct
    type target = Typed_sql_private.Query.lock_target

    let target = Typed_sql_private.Query.lock_target
    let for_update = Typed_sql_private.Query.for_update
    let having = Typed_sql_private.Query.having
    let fetch_with_ties = Typed_sql_private.Query.fetch_with_ties
    let fetch_with_ties_param = Typed_sql_private.Query.fetch_with_ties_param
    let limit_param_opt = Typed_sql_private.Query.limit_param_opt
    let offset_param_opt = Typed_sql_private.Query.offset_param_opt
    let intersect_all = Typed_sql_private.Query.intersect_all
    let except_all = Typed_sql_private.Query.except_all
  end

  module Cte = Typed_sql_private.Cte.Postgresql
end

module Constraint_error = Typed_sql_private.Constraint_error
module Compile_error = Typed_sql_private.Compile_error
module Affected_rows = Typed_sql_private.Affected_rows
