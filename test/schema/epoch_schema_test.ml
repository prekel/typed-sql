open! Base
open Typed_sql
open Infix
module Samples = Epoch_schema.Time_samples

let%expect_test "type rules preserve timestamp descriptors and nullable comparison inputs"
  =
  let query =
    Query.(
      from Samples.table
      |> where (fun row -> Samples.instant row >=$ -1L &&. (Samples.wall row <$ Some 1L))
      |> select Samples.projection)
  in
  let statement = Statement.query_many ~dialect:Dialect.postgresql query in
  let sql, inspection = Statement.inspect_exn ~dialect:Postgresql statement in
  Stdlib.print_endline sql;
  [%expect
    {|
    SELECT
      t0."instant",
      t0."wall"
    FROM "public"."time_samples" AS t0
    WHERE
      (
        (t0."instant" >= $1)
        AND (t0."wall" < CAST($2 AS "pg_catalog"."timestamp"))
      )
    |}];
  Sexp.List (List.map inspection.parameters ~f:Statement.sexp_of_parameter)
  |> Sexp.to_string_hum
  |> Stdlib.print_endline;
  [%expect
    {|
    (((position 1) (placeholder $1) (name ()) (db_type "epoch us (timestamptz)")
      (dialect_type ("timestamp with time zone"))
      (value ((Encoded 1969-12-31T23:59:59.999999-00:00))))
     ((position 2) (placeholder $2) (name ())
      (db_type "option(epoch us (local UTC))")
      (dialect_type ("\"pg_catalog\".\"timestamp\""))
      (value ((Encoded "1970-01-01 00:00:00.000001")))))
    |}]
;;

let%test "one handler filters generated columns with different nullability" =
  let filtered ~table ~project ~fields ~field ~op ~value =
    let open Result.Let_syntax in
    let%map predicate = Column_filter.predicate ~fields ~field ~op ~value in
    Query.(from table |> where predicate |> select project)
  in
  let fields =
    [ "moment", Column.pack Samples.instant_column
    ; "local", Column.pack Samples.wall_column
    ]
  in
  let bound field text =
    let query =
      filtered
        ~table:Samples.table
        ~project:Samples.projection
        ~fields
        ~field
        ~op:">="
        ~value:(Some text)
      |> Result.ok
      |> Option.value_exn
    in
    let statement = Statement.query_many ~dialect:Dialect.postgresql query in
    match Statement.inspect_exn ~dialect:Postgresql statement with
    | _, { parameters = [ { value = Some (Statement.Encoded actual); _ } ]; _ } -> actual
    | _ -> failwith "expected a single timestamp"
  in
  String.equal (bound "local" "1969-12-31 23:59:59.999999") "1969-12-31 23:59:59.999999"
  && String.equal
       (bound "moment" "1970-01-01T01:00:00.000001+01:00")
       "1970-01-01T00:00:00.000001-00:00"
;;
