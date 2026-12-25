open! Base

type (_, _) nullability =
  | Non_null : ('a, 'a) nullability
  | Optional : ('a, 'a option) nullability

type ('row, 'base, 'value) t =
  { table : 'row Table.t
  ; name : Identifier.t
  ; nullability : ('base, 'value) nullability
  ; base_db_type : 'base Db_type.t
  ; db_type : 'value Db_type.t
  }

type 'row packed =
  | Required : ('row, 'a, 'a) t -> 'row packed
  | Nullable : ('row, 'a, 'a option) t -> 'row packed

let pack : type row a b. (row, a, b) t -> row packed =
  fun column ->
  match column.nullability with
  | Non_null -> Required column
  | Optional -> Nullable column
;;

let v table name db_type =
  { table; name; nullability = Non_null; base_db_type = db_type; db_type }
;;

let v_exn table name db_type = v table (Identifier.of_string_exn name) db_type

let nullable_v table name base_db_type =
  { table
  ; name
  ; nullability = Optional
  ; base_db_type
  ; db_type = Db_type.option base_db_type
  }
;;

let nullable_v_exn table name db_type =
  nullable_v table (Identifier.of_string_exn name) db_type
;;

let table column = column.table
let name column = column.name
let base_db_type column = column.base_db_type
let db_type column = column.db_type

let source_id_for reference column =
  if Table.equal (Table_ref.table reference) column.table then
    Table_ref.source_id reference
  else
    Table_ref.create column.table |> Table_ref.source_id
;;
