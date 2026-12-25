open! Base
open Typed_sql

type left
type right

let table : left Table.t = Table.v_exn "a"
let other : right Table.t = Table.v_exn "b"
let id = Column.v_exn table "id" Db_type.int
let foreign = Column.v_exn other "id" Db_type.int
let fields = [ "id", Column.pack foreign ]

let query =
  let predicate =
    Column_filter.predicate ~fields ~field:"id" ~op:"=" ~value:(Some "1")
    |> Result.ok
    |> Option.value_exn
  in
  Query.(
    from table
    |> where predicate
    |> select (fun row -> Projection.expr (Expr.column row id)))
;;
