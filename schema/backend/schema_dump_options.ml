open! Base
open Typed_sql_schema

type token =
  | Star
  | Literal of char

type selector =
  | Schema of Identifier.t
  | Pattern of
      { source : string
      ; schema : Identifier.t
      ; tokens : token list
      }

type options =
  { uri : string option
  ; included_tables : (Identifier.t * Identifier.t) list
  ; excluded_tables : (Identifier.t * Identifier.t) list
  ; selectors : selector list
  ; strict : bool
  ; output : string option
  }

type argument_error =
  | Help
  | Usage

let parse_identifier source start =
  let length = String.length source in
  if Int.(start >= length) then
    Error "missing identifier"
  else if Char.equal source.[start] '"' then (
    let buffer = Stdlib.Buffer.create 16 in
    let rec quoted index =
      if Int.(index >= length) then
        Error "unterminated quoted identifier"
      else if Char.equal source.[index] '"' then
        if Int.(index + 1 < length) && Char.equal source.[index + 1] '"' then (
          Stdlib.Buffer.add_char buffer '"';
          quoted (index + 2))
        else
          Ok (Stdlib.Buffer.contents buffer, index + 1)
      else (
        Stdlib.Buffer.add_char buffer source.[index];
        quoted (index + 1))
    in
    quoted (start + 1))
  else (
    let rec unquoted index =
      if Int.(index >= length) || Char.equal source.[index] '.' then
        Ok (String.sub source ~pos:start ~len:(index - start), index)
      else if Char.equal source.[index] '"' then
        Error "a quote must begin an identifier"
      else
        unquoted (index + 1)
    in
    unquoted start)
;;

let parse_pair source =
  let open Result.Let_syntax in
  let length = String.length source in
  let invalid = "expected SCHEMA.TABLE" in
  let identifier pos =
    parse_identifier source pos |> Result.map_error ~f:(fun _ -> invalid)
  in
  let%bind schema, separator = identifier 0 in
  if Int.(separator >= length) || not (Char.equal source.[separator] '.') then
    Error invalid
  else (
    let%bind table, end_index = identifier (separator + 1) in
    if Int.(end_index <> length) || String.is_empty table then
      Error invalid
    else (
      let%map schema =
        Identifier.of_string schema |> Result.map_error ~f:(fun _ -> invalid)
      in
      schema, table))
;;

let parse_qualified_table source =
  let open Result.Let_syntax in
  let%bind schema, table = parse_pair source in
  let%map table =
    Identifier.of_string table |> Result.map_error ~f:(fun _ -> "expected SCHEMA.TABLE")
  in
  schema, table
;;

let parse_schema source =
  match parse_identifier source 0 with
  | Ok (name, pos) when Int.(pos = String.length source) ->
    Identifier.of_string name |> Result.ok
  | _ -> None
;;

let parse_pattern source =
  let rec parse acc = function
    | [] -> Some (List.rev acc)
    | '*' :: rest -> parse (Star :: acc) rest
    | '\\' :: (('*' | '\\') as c) :: rest -> parse (Literal c :: acc) rest
    | '\\' :: _ -> None
    | c :: rest -> parse (Literal c :: acc) rest
  in
  match parse_pair source with
  | Error _ -> None
  | Ok (schema, pattern) ->
    Option.map
      (parse [] (String.to_list pattern))
      ~f:(fun tokens -> Pattern { source; schema; tokens })
;;

(* Only the most recent star needs to be retried. Table names are at most
   63 bytes, and a star may consume any number of bytes, including zero. *)
let matches tokens name =
  let length = String.length name in
  let rec loop pos tokens retry =
    match tokens with
    | [] when Int.(pos = length) -> true
    | Literal c :: tail when Int.(pos < length) && Char.equal name.[pos] c ->
      loop (pos + 1) tail retry
    | Star :: tail -> loop pos tail (Some (pos, tail))
    | _ ->
      (match retry with
       | Some (start, tail) when Int.(start < length) ->
         loop (start + 1) tail (Some (start + 1, tail))
       | _ -> false)
  in
  loop 0 tokens None
;;

let empty =
  { uri = None
  ; included_tables = []
  ; excluded_tables = []
  ; selectors = []
  ; strict = false
  ; output = None
  }
;;

let parse_args arguments =
  let rec loop options = function
    | [] ->
      Ok
        { options with
          included_tables = List.rev options.included_tables
        ; excluded_tables = List.rev options.excluded_tables
        ; selectors = List.rev options.selectors
        }
    | [ "--help" ] | [ "-h" ] -> Error Help
    | "--strict" :: rest -> loop { options with strict = true } rest
    | "--output" :: path :: rest
      when Option.is_none options.output && not (String.is_prefix path ~prefix:"-") ->
      loop { options with output = Some path } rest
    | "--include-schema" :: name :: rest when not (String.is_prefix name ~prefix:"--") ->
      (match parse_schema name with
       | None -> Error Usage
       | Some schema ->
         loop { options with selectors = Schema schema :: options.selectors } rest)
    | "--include-table-pattern" :: name :: rest ->
      (match parse_pattern name with
       | None -> Error Usage
       | Some selector ->
         loop { options with selectors = selector :: options.selectors } rest)
    | "--include-table" :: name :: rest ->
      (match parse_qualified_table name with
       | Error _ -> Error Usage
       | Ok table ->
         loop { options with included_tables = table :: options.included_tables } rest)
    | "--exclude-table" :: name :: rest ->
      (match parse_qualified_table name with
       | Error _ -> Error Usage
       | Ok table ->
         loop { options with excluded_tables = table :: options.excluded_tables } rest)
    | uri :: rest
      when (not (String.is_prefix uri ~prefix:"-")) && Option.is_none options.uri ->
      loop { options with uri = Some uri } rest
    | _ -> Error Usage
  in
  loop empty arguments
;;

let has_schema schema table =
  Option.equal Identifier.equal (Schema_ir.table_schema table) (Some schema)
;;

let has_table (schema, name) table =
  has_schema schema table && Identifier.equal (Schema_ir.table_name table) name
;;

let selected selector table =
  match selector with
  | Schema schema -> has_schema schema table
  | Pattern { schema; tokens; _ } ->
    has_schema schema table
    && matches tokens (Identifier.to_string (Schema_ir.table_name table))
;;

let filter options schema =
  let tables = Schema_ir.tables schema in
  let validate kind requested =
    match
      List.find requested ~f:(fun requested ->
        not (List.exists tables ~f:(has_table requested)))
    with
    | Some (schema_name, table_name) ->
      Error
        (kind
         ^ " table not found: "
         ^ Identifier.to_string schema_name
         ^ "."
         ^ Identifier.to_string table_name)
    | None -> Ok ()
  in
  let open Result.Let_syntax in
  let%bind () = validate "included" options.included_tables in
  let%bind () = validate "excluded" options.excluded_tables in
  let%map () =
    if options.strict then (
      match
        List.find options.selectors ~f:(fun s -> not (List.exists tables ~f:(selected s)))
      with
      | None -> Ok ()
      | Some (Schema schema) ->
        Error ("schema matched no tables: " ^ Identifier.to_string schema)
      | Some (Pattern { source; _ }) ->
        Error ("table pattern matched no tables: " ^ source))
    else
      Ok ()
  in
  let all = List.is_empty options.included_tables && List.is_empty options.selectors in
  List.filter tables ~f:(fun table ->
    (all
     || List.exists options.included_tables ~f:(fun name -> has_table name table)
     || List.exists options.selectors ~f:(fun s -> selected s table))
    && not (List.exists options.excluded_tables ~f:(fun name -> has_table name table)))
;;

let filter_tables ~included_tables ~excluded_tables schema =
  Result.map
    (filter { empty with included_tables; excluded_tables } schema)
    ~f:Schema_ir.v
;;

let select_tables options schema =
  let compare_id a b = String.compare (Identifier.to_string a) (Identifier.to_string b) in
  let compare a b =
    let order =
      Option.compare compare_id (Schema_ir.table_schema a) (Schema_ir.table_schema b)
    in
    if Int.(order = 0) then
      compare_id (Schema_ir.table_name a) (Schema_ir.table_name b)
    else
      order
  in
  Result.map (filter options schema) ~f:(fun tables ->
    Schema_ir.v (List.dedup_and_sort tables ~compare))
;;

let write path snapshot =
  try
    (match path with
     | None -> Stdlib.print_string snapshot
     | Some path ->
       let temp_dir = Stdlib.Filename.dirname path in
       let file, channel =
         Stdlib.Filename.open_temp_file ~temp_dir ".typed-sql-" ".tmp"
       in
       (try
          Stdlib.output_string channel snapshot;
          Stdlib.close_out channel;
          Stdlib.Sys.rename file path
        with
        | exn ->
          Stdlib.close_out_noerr channel;
          (try Stdlib.Sys.remove file with
           | Sys_error _ -> ());
          raise exn));
    Ok ()
  with
  | Sys_error message -> Error message
;;

let main ~program ~dump =
  let usage =
    "Usage: " ^ program
    ^ " [--include-table SCHEMA.TABLE]... [--include-schema SCHEMA]... "
    ^ "[--include-table-pattern SCHEMA.GLOB]... [--exclude-table SCHEMA.TABLE]... "
    ^ "[--strict] [--output FILE] [POSTGRESQL_URI]\n"
    ^ "GLOB is case-sensitive: * matches any string, \\* and \\\\ are literal. "
    ^ "--strict rejects each unmatched schema or pattern."
  in
  let run options =
    let open Result.Let_syntax in
    let%bind schema = dump (Option.value options.uri ~default:"postgresql://") in
    let%bind schema = select_tables options schema in
    write options.output (Schema_snapshot.to_string schema)
  in
  match parse_args (List.tl_exn (Array.to_list Stdlib.Sys.argv)) with
  | Error Help -> Stdlib.print_endline usage
  | Error Usage ->
    Stdlib.prerr_endline usage;
    Stdlib.exit 2
  | Ok options ->
    (match run options with
     | Ok () -> ()
     | Error message ->
       Stdlib.prerr_endline (program ^ ": " ^ message);
       Stdlib.exit 1)
;;
