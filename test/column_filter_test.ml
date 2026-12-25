open! Base
open Typed_sql

type row

let table : row Table.t = Table.v_exn "samples"
let id = Column.v_exn table "key" Db_type.int
let score = Column.nullable_v_exn table "score" Db_type.int64

let mapped prefix =
  Db_type.map
    ~name:"int"
    ~encode:(fun value -> Ok (prefix ^ value))
    ~decode:(fun value -> Ok (String.uppercase value))
    Db_type.text
;;

let fields =
  [ "id", Column.pack id
  ; "rank", Column.pack score
  ; "flag", Column.pack (Column.v_exn table "flag" Db_type.bool)
  ; "a", Column.pack (Column.v_exn table "a" (mapped "A"))
  ; "b", Column.pack (Column.v_exn table "b" (mapped "B"))
  ; ( "array"
    , Column.pack (Column.v_exn table "items" (Db_type.Postgresql.array Db_type.int)) )
  ; "wall", Column.pack (Column.v_exn table "wall" Db_type.Postgresql.local_timestamp)
  ]
;;

let predicate field op value = Column_filter.predicate ~fields ~field ~op ~value

let query field op value =
  let filter = predicate field op value |> Result.ok |> Option.value_exn in
  Query.(
    from table |> where filter |> select (fun row -> Projection.expr (Expr.column row id)))
;;

let inspect dialect field op value =
  Statement.query_many ~dialect:Dialect.portable (query field op value)
  |> Statement.inspect_exn ~dialect
;;

let print dialect =
  let sql, inspection = inspect dialect "rank" ">=" (Some "-42") in
  (match inspection.parameters with
   | [ { value = Some (Statement.Encoded "-42"); _ } ] -> ()
   | _ -> failwith "expected a single negative bound");
  Stdlib.print_endline sql
;;

let%expect_test "PostgreSQL nullable range" =
  print Postgresql;
  [%expect
    {|
    SELECT
      t0."key"
    FROM "samples" AS t0
    WHERE
      (t0."score" >= $1)
    |}]
;;

let%expect_test "SQLite nullable range" =
  print Sqlite;
  [%expect
    {|
    SELECT
      t0."key"
    FROM "samples" AS t0
    WHERE
      (t0."score" >= ?1)
    |}]
;;

let%test "unknown field" =
  match predicate "key" "=" (Some "2") with
  | Error Unknown_field -> true
  | _ -> false
;;

let%test "reject unlisted operators" =
  List.for_all [ "LIKE"; "= 0 OR"; "IS NULL" ] ~f:(fun op ->
    match predicate "id" op None with
    | Error Invalid_operator -> true
    | _ -> false)
;;

let%test "booleans are not ordered" =
  match predicate "flag" "<" (Some "true") with
  | Error Invalid_operator -> true
  | _ -> false
;;

let%test "invalid input" =
  List.for_all [ None; Some "bad"; Some "2147483648" ] ~f:(fun v ->
    match predicate "id" "=" v with
    | Error (Invalid_value _) -> true
    | _ -> false)
;;

let%test "null tests reject a value" =
  match predicate "rank" "IS NULL" (Some "1") with
  | Error (Invalid_value _) -> true
  | _ -> false
;;

let%test "unsupported arrays" =
  match predicate "array" "=" (Some "{}") with
  | Error (Unsupported_type _) -> true
  | _ -> false
;;

let%test "SQL comparison operators retain their spelling" =
  List.for_all [ "="; "<>"; ">"; ">="; "<"; "<=" ] ~f:(fun op ->
    let sql, _ = inspect Postgresql "id" op (Some "1") in
    String.is_substring sql ~substring:(" " ^ op ^ " $1"))
;;

let%test "nullable checks have no bind value" =
  List.for_all [ "IS NULL"; "IS NOT NULL" ] ~f:(fun op ->
    let sql, inspection = inspect Sqlite "rank" op None in
    List.is_empty inspection.parameters && String.is_substring sql ~substring:op)
;;

let%test "maps with identical names decode and bind using the selected codec" =
  List.for_all
    [ "a", "A"; "b", "B" ]
    ~f:(fun (field, prefix) ->
      let sql, inspection = inspect Postgresql field "=" (Some "x' OR 1=1") in
      (not (String.is_substring sql ~substring:"OR 1=1"))
      &&
      match inspection.parameters with
      | [ { value = Some (Statement.Encoded value); _ } ] ->
        String.equal value (prefix ^ "X' OR 1=1")
      | _ -> false)
;;

let%test "local timestamp still requires PostgreSQL" =
  match
    Statement.query_many
      ~dialect:Dialect.sqlite
      (query "wall" "<" (Some "2024-01-01 00:00:00"))
  with
  | exception Statement.Definition_error _ -> true
  | _ -> false
;;

let%test_module "scalar inputs" =
  (module struct
    let filter typ text =
      let fields = [ "x", Column.pack (Column.v_exn table "x" typ) ] in
      Column_filter.predicate ~fields ~field:"x" ~op:"<" ~value:(Some text)
    ;;

    let bound typ text expected =
      let apply = filter typ text |> Result.ok |> Option.value_exn in
      let statement =
        Statement.query_many
          ~dialect:Dialect.postgresql
          Query.(
            from table
            |> where apply
            |> select (fun row -> Projection.expr (Expr.column row id)))
      in
      match Statement.inspect_exn ~dialect:Postgresql statement with
      | _, { parameters = [ { value = Some (Statement.Encoded actual); _ } ]; _ } ->
        String.equal expected actual
      | _ -> false
    ;;

    let%test "floating point parameter" = bound Db_type.float "0.5" "0.5"

    let%test "exact numeric parameter" =
      bound Db_type.numeric "9007199254740993" "9007199254740993"
    ;;

    let%test "calendar date" = bound Db_type.date "1969-12-31" "1969-12-31"

    let%test "timestamp mapped to epoch microseconds" =
      bound
        Epoch.Timestamptz.db_type
        "1970-01-01T01:00:00.000001+01:00"
        "1970-01-01T00:00:00.000001-00:00"
    ;;

    let%test "UUID" =
      let uuid = "123e4567-e89b-12d3-a456-426614174000" in
      bound Db_type.uuid uuid uuid
    ;;

    let unsupported typ =
      match filter typ "0" with
      | Error (Unsupported_type _) -> true
      | _ -> false
    ;;

    let%test "binary transport" = unsupported Db_type.bytes

    let%test "named SQL types do not inherit text ordering" =
      unsupported Db_type.Postgresql.json
    ;;

    let%test "array lists" = unsupported (Db_type.Postgresql.array_list Db_type.int)
    let%test "a nullable base is not a scalar" = unsupported (Db_type.option Db_type.text)
  end)
;;

let%test "IS NOT NULL rejects an extra argument" =
  match predicate "rank" "IS NOT NULL" (Some "1") with
  | Error (Invalid_value _) -> true
  | _ -> false
;;
