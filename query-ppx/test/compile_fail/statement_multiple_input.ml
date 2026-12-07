open! Base

let statement =
  [%pgsql.statement fun id _extra -> "DELETE FROM typed_sql_query_items WHERE id = $id"]
;;
