open! Base

type error =
  | Unknown_field
  | Invalid_operator
  | Invalid_value of string
  | Unsupported_type of string

let rec comparisons : type a. a Db_type.t -> [ `Equality | `Ordered | `Unsupported ] =
  function
  | Bool_type -> `Equality
  | Int_type
  | Int64_type
  | Float_type
  | Numeric_type
  | Text_type
  | Date_type
  | Timestamp_type
  | Uuid_type -> `Ordered
  | Map_type { repr; _ } -> comparisons repr
  | Named_type { schema; name; _ }
    when String.equal (Identifier.to_string schema) "pg_catalog"
         && String.equal (Identifier.to_string name) "timestamp" -> `Ordered
  | Bytes_type
  | Named_type _
  | Array_type _
  | Array_list_type _
  | Option_type _
  | Json_result_type _ -> `Unsupported
;;

let comparison op typ =
  match comparisons typ, op with
  | `Unsupported, _ -> Error (Unsupported_type (Db_type.name typ))
  | _, "=" -> Ok Ast.Eq
  | _, "<>" -> Ok Ast.Neq
  | `Ordered, "<" -> Ok Ast.Lt
  | `Ordered, "<=" -> Ok Ast.Lte
  | `Ordered, ">" -> Ok Ast.Gt
  | `Ordered, ">=" -> Ok Ast.Gte
  | _ -> Error Invalid_operator
;;

let predicate ~fields ~field ~op ~value =
  let compare column wrap =
    let open Result.Let_syntax in
    let typ = Column.base_db_type column in
    let%bind operator = comparison op typ in
    let%bind source = Result.of_option value ~error:(Invalid_value "missing value") in
    let%map parsed =
      Db_type.Postgresql.decode_text typ source
      |> Result.map_error ~f:(fun message -> Invalid_value message)
    in
    fun row -> Expr.compare_value operator (Expr.column row column) (wrap parsed)
  in
  match List.Assoc.find fields field ~equal:String.equal with
  | None -> Error Unknown_field
  | Some (Column.Required column) -> compare column Fn.id
  | Some (Column.Nullable column) ->
    (match op, value with
     | "IS NULL", None -> Ok (fun row -> Expr.is_null (Expr.column row column))
     | "IS NOT NULL", None -> Ok (fun row -> Expr.is_not_null (Expr.column row column))
     | ("IS NULL" | "IS NOT NULL"), Some _ -> Error (Invalid_value "unexpected value")
     | _ -> compare column Option.some)
;;
