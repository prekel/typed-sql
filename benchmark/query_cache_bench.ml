open! Base
module C = Typed_sql_ppx_cache.Query_cache
module P = Typed_sql_pgocaml_ppx.Query_cache
module S = Typed_sql_schema.Schema_ir
module I = Typed_sql_schema.Identifier

let read path = Stdlib.In_channel.with_open_bin path Stdlib.In_channel.input_all

let write path text =
  Stdlib.Out_channel.with_open_bin path (fun channel ->
    Stdlib.Out_channel.output_string channel text)
;;

let checked = Result.ok_or_failwith
let now = Unix.gettimeofday
let consume value = ignore (Stdlib.Sys.opaque_identity value)

let synthetic ~queries ~fields ~sql_bytes =
  let text =
    { S.schema = I.of_string_exn "pg_catalog"
    ; name = I.of_string_exn "text"
    ; kind = S.Native_scalar
    }
  in
  let names =
    List.init fields ~f:(fun index -> String.of_char (Char.of_int_exn (97 + index)))
  in
  let columns =
    List.mapi names ~f:(fun index name ->
      (if Int.equal index 0 then
         "$1 "
       else
         "'' ")
      ^ name)
    |> String.concat ~sep:","
  in
  let result = List.map names ~f:(fun name -> { C.name; typ = text; nullable = true }) in
  let entries =
    List.init queries ~f:(fun index ->
      let sql = "SELECT " ^ columns ^ " /*" ^ Printf.sprintf "%08d" index in
      let sql =
        sql ^ String.make (Int.max 0 (sql_bytes - String.length sql - 2)) 'x' ^ "*/"
      in
      { C.sql
      ; kind = C.Select
      ; top_level_only = false
      ; parameters = [ text ]
      ; result = Some result
      })
  in
  C.create ~role:"benchmark" ~search_path:"public" entries |> checked
;;

let embedded_json source =
  let structure = Ppxlib.Parse.implementation (Stdlib.Lexing.from_string source) in
  let strings = ref [] in
  let visitor =
    object
      inherit Ppxlib.Ast_traverse.iter as super

      method! expression expression =
        (match expression.pexp_desc with
         | Pexp_constant (Pconst_string (value, _, _))
           when String.is_prefix value ~prefix:"{\"version\":" ->
           strings := value :: !strings
         | _ -> ());
        super#expression expression
    end
  in
  visitor#structure structure;
  match !strings with
  | [ source ] -> source
  | _ -> failwith "expected one embedded query-cache JSON literal"
;;

let percentile values fraction =
  let sorted = List.sort values ~compare:Float.compare in
  List.nth_exn
    sorted
    (Int.max
       0
       (Float.to_int (Float.round_up (fraction *. Float.of_int (List.length sorted))) - 1))
;;

let measure ~samples ~warmups name operation =
  for _ = 1 to warmups do
    operation ()
  done;
  let started = now () in
  operation ();
  let seconds = Float.max 0.000001 (now () -. started) in
  let batch = Int.max 1 (Int.min 100_000 (Float.to_int (0.01 /. seconds))) in
  let results =
    List.init samples ~f:(fun _ ->
      Stdlib.Gc.full_major ();
      let before = Stdlib.Gc.quick_stat () in
      let started = now () in
      for _ = 1 to batch do
        operation ()
      done;
      let elapsed = now () -. started in
      let after = Stdlib.Gc.quick_stat () in
      let count = Float.of_int batch in
      let words =
        after.minor_words +. after.major_words -. after.promoted_words
        -. before.minor_words -. before.major_words +. before.promoted_words
      in
      ( elapsed /. count
      , words *. Float.of_int (Stdlib.Sys.word_size / 8) /. count
      , Float.of_int (after.minor_collections - before.minor_collections) /. count
      , Float.of_int (after.major_collections - before.major_collections) /. count ))
  in
  let median f =
    let sorted = List.map results ~f |> List.sort ~compare:Float.compare in
    let middle = List.length sorted / 2 in
    `Float
      (if Int.(List.length sorted % 2 = 0) then
         (List.nth_exn sorted (middle - 1) +. List.nth_exn sorted middle) /. 2.
       else
         List.nth_exn sorted middle)
  in
  `Assoc
    [ "name", `String name
    ; "batch", `Int batch
    ; "median_seconds", median (fun (seconds, _, _, _) -> seconds)
    ; ( "p95_seconds"
      , `Float (percentile (List.map results ~f:(fun (seconds, _, _, _) -> seconds)) 0.95)
      )
    ; "median_allocated_bytes", median (fun (_, bytes, _, _) -> bytes)
    ; "median_minor_collections", median (fun (_, _, count, _) -> count)
    ; "median_major_collections", median (fun (_, _, _, count) -> count)
    ]
;;

let () =
  let queries = ref 100 in
  let fields = ref 4 in
  let sql_bytes = ref 128 in
  let samples = ref 20 in
  let warmups = ref 2 in
  let cache_path = ref "" in
  let output = ref "" in
  Stdlib.Arg.parse
    [ "--queries", Stdlib.Arg.Set_int queries, "Synthetic query count"
    ; "--fields", Stdlib.Arg.Set_int fields, "Synthetic result width (1-26)"
    ; "--sql-bytes", Stdlib.Arg.Set_int sql_bytes, "Minimum synthetic SQL length"
    ; "--samples", Stdlib.Arg.Set_int samples, "Measurement repetitions"
    ; "--warmups", Stdlib.Arg.Set_int warmups, "Warmup repetitions"
    ; "--cache", Stdlib.Arg.Set_string cache_path, "Existing v3 JSON cache"
    ; "--output", Stdlib.Arg.Set_string output, "Existing artifact directory"
    ]
    (fun _ -> failwith "unexpected positional argument")
    "query_cache_bench --output DIR [--cache PATH]";
  if
    Int.(
      !queries < 1
      || !fields < 1
      || !fields > 26
      || !sql_bytes < 1
      || !samples < 1
      || !warmups < 0)
    || String.is_empty !output
  then
    failwith "invalid benchmark options";
  let prepared_at = now () in
  let cache, readable =
    if String.is_empty !cache_path then (
      let cache = synthetic ~queries:!queries ~fields:!fields ~sql_bytes:!sql_bytes in
      cache, C.to_string cache)
    else (
      let source = read !cache_path in
      C.of_string source |> checked, source)
  in
  let entries = C.entries cache in
  if List.is_empty entries then
    failwith "benchmark needs at least one query";
  let generated_at = now () in
  let provider = C.codegen ~target:`Pgocaml_ppx cache in
  let codegen_seconds = now () -. generated_at in
  let compact = embedded_json provider in
  let loaded = C.of_string compact |> checked in
  if not (String.equal (C.to_string loaded) (C.to_string cache)) then
    failwith "embedded metadata changed during codegen";
  List.iter entries ~f:(fun entry ->
    match C.find loaded ~sql:entry.sql with
    | Some found when String.equal found.sql entry.sql -> ()
    | _ -> failwith "cache lookup failed");
  let miss = "SELECT /* absent benchmark query */ -918273645" in
  if Option.is_some (C.find loaded ~sql:miss) then
    failwith "missing SQL unexpectedly exists";
  write (Stdlib.Filename.concat !output "cache.json") readable;
  write (Stdlib.Filename.concat !output "cache_provider.ml") provider;
  write (Stdlib.Filename.concat !output "zero.ml") "let value = 1\n";
  if String.is_empty !cache_path then (
    let query =
      (List.hd_exn entries).sql |> String.substr_replace_all ~pattern:"$1" ~with_:"$value"
    in
    let quotation index =
      Printf.sprintf "let query%d dbh value = [%%pgsql dbh %S]\n" index query
    in
    write (Stdlib.Filename.concat !output "one.ml") (quotation 0);
    write
      (Stdlib.Filename.concat !output "ten.ml")
      (List.init 10 ~f:quotation |> String.concat));
  let preparation_seconds = now () -. prepared_at in
  let hit_sql = (List.nth_exn entries (List.length entries / 2)).sql in
  let pairs = List.map entries ~f:(fun entry -> entry.sql, entry) in
  let metadata = Yojson.Safe.from_string compact in
  let role = Yojson.Safe.Util.(member "role" metadata |> to_string) in
  let search_path = Yojson.Safe.Util.(member "search_path" metadata |> to_string) in
  let operations =
    [ ("json_compact", fun () -> consume (Yojson.Safe.from_string compact))
    ; ("shared_compact", fun () -> consume (C.of_string compact |> checked))
    ; ("shared_readable", fun () -> consume (C.of_string readable |> checked))
    ; ("pgocaml_compact", fun () -> consume (P.of_string compact |> checked))
    ; ("create", fun () -> consume (C.create ~role ~search_path entries |> checked))
    ; ("index_build", fun () -> consume (Map.of_alist (module String) pairs))
    ; ( "kind_scan"
      , fun () ->
          List.iter entries ~f:(fun entry ->
            consume (Typed_sql_ppx_cache.Query_kind.analyze entry.sql)) )
    ; ( "lookup_hit"
      , fun () ->
          if Option.is_none (C.find loaded ~sql:hit_sql) then
            failwith "query disappeared" )
    ; ( "lookup_miss"
      , fun () ->
          if Option.is_some (C.find loaded ~sql:miss) then
            failwith "unexpected lookup result" )
    ]
  in
  let measurements =
    List.map operations ~f:(fun (name, operation) ->
      measure ~samples:!samples ~warmups:!warmups name operation)
  in
  let json =
    `Assoc
      [ "queries", `Int (List.length entries)
      ; "readable_bytes", `Int (String.length readable)
      ; "embedded_bytes", `Int (String.length compact)
      ; "provider_bytes", `Int (String.length provider)
      ; "ocaml_version", `String Stdlib.Sys.ocaml_version
      ; "samples", `Int !samples
      ; "warmups", `Int !warmups
      ; "preparation_seconds", `Float preparation_seconds
      ; "codegen_seconds", `Float codegen_seconds
      ; "measurements", `List measurements
      ]
  in
  Yojson.Safe.pretty_to_channel Stdlib.stdout json;
  Stdlib.print_newline ()
;;
