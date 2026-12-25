open! Base
module T = Caqti.Template

type constraint_kind = Typed_sql.Constraint_error.kind =
  | Unique
  | Foreign_key
  | Not_null
  | Check
  | Restrict
  | Exclusion
  | Other

type error =
  | Compile of Typed_sql.Statement.definition_error
  | Unsupported_dialect of string
  | Dialect_mismatch of
      { expected : Typed_sql.Dialect.t
      ; connection : Typed_sql.Dialect.t
      }
  | Parameter of Typed_sql.Statement.binding_error
  | Codec of string
  | Constraint_violation of
      { kind : constraint_kind
      ; message : string
      ; cause : Caqti.Error.t
      }
  | Rollback_failed of
      { error : error
      ; rollback_error : error
      }
  | Caqti of Caqti.Error.t

let rec error_to_string = function
  | Compile { dialect; error } ->
    Stdlib.Printf.sprintf
      "statement compilation failed for %s: %s"
      (Typed_sql.Dialect.to_string dialect)
      (Typed_sql.Compile_error.to_string error)
  | Unsupported_dialect dialect ->
    Stdlib.Printf.sprintf "unsupported Caqti dialect: %s" dialect
  | Dialect_mismatch { expected; connection } ->
    Stdlib.Printf.sprintf
      "statement requires %s but the connection uses %s"
      (Typed_sql.Dialect.to_string expected)
      (Typed_sql.Dialect.to_string connection)
  | Parameter { name; message } ->
    let message =
      match message with
      | Typed_sql.Statement.Unknown_parameter_slot -> "unknown parameter slot"
      | Typed_sql.Statement.Negative_pagination_value value ->
        Stdlib.Printf.sprintf "must be non-negative, got %d" value
    in
    (match name with
     | None -> Stdlib.Printf.sprintf "parameter %s" message
     | Some name -> Stdlib.Printf.sprintf "parameter %s %s" name message)
  | Codec message -> Stdlib.Printf.sprintf "codec failed: %s" message
  | Constraint_violation { kind; message; _ } ->
    Typed_sql.Constraint_error.create ~kind ~message ()
    |> Typed_sql.Constraint_error.to_string
  | Rollback_failed { error; rollback_error } ->
    Stdlib.Printf.sprintf
      "%s; rollback failed: %s"
      (error_to_string error)
      (error_to_string rollback_error)
  | Caqti error -> Caqti.Error.show error
;;

let pp_error formatter error =
  Stdlib.Format.pp_print_string formatter (error_to_string error)
;;

module Profile = struct
  type operation =
    | Resolve
    | Fetch
    | Fetch_one
    | Fetch_opt
    | Execute

  type failure =
    | Compile
    | Parameter
    | Encode
    | Database
    | Decode
    | Dialect
    | Cancelled
    | Raised

  type outcome =
    | Succeeded
    | Failed of failure

  type durations =
    { prepare : float option
    ; database : float option
    ; decode : float option
    ; total : float
    }

  type event =
    { name : string option
    ; operation : operation
    ; dialect : Typed_sql.Dialect.t option
    ; fingerprint : string option
    ; parameter_count : int option
    ; row_count : int option
    ; outcome : outcome
    ; durations : durations
    }

  type observer = event -> unit

  let operation_to_string = function
    | Resolve -> "resolve"
    | Fetch -> "fetch"
    | Fetch_one -> "fetch_one"
    | Fetch_opt -> "fetch_opt"
    | Execute -> "execute"
  ;;

  let operation_tag = function
    | Resolve -> "r"
    | Fetch -> "f"
    | Fetch_one -> "1"
    | Fetch_opt -> "?"
    | Execute -> "x"
  ;;
end

module Profiler = struct
  type entry =
    { name : string option
    ; operation : Profile.operation
    ; fingerprint : string option
    ; parameter_count : int option
    ; calls : int
    ; failures : int
    ; rows : int
    ; prepare_seconds : float
    ; database_seconds : float
    ; decode_seconds : float
    ; total_seconds : float
    ; max_prepare_seconds : float
    ; max_database_seconds : float
    ; max_decode_seconds : float
    ; max_total_seconds : float
    }

  type snapshot =
    { entries : entry list
    ; overflow_calls : int
    ; overflow_seconds : float
    }

  type aggregate =
    { name : string option
    ; operation : Profile.operation
    ; fingerprint : string option
    ; mutable parameter_count : int option
    ; mutable calls : int
    ; mutable failures : int
    ; mutable rows : int
    ; mutable prepare_seconds : float
    ; mutable database_seconds : float
    ; mutable decode_seconds : float
    ; mutable total_seconds : float
    ; mutable max_prepare_seconds : float
    ; mutable max_database_seconds : float
    ; mutable max_decode_seconds : float
    ; mutable max_total_seconds : float
    }

  type t =
    { max_shapes : int
    ; aggregates : aggregate Hashtbl.M(String).t
    ; mutable overflow_calls : int
    ; mutable overflow_seconds : float
    }

  let create ?(max_shapes = 1024) () =
    if max_shapes <= 0 then
      Stdlib.invalid_arg "Profiler.create: max_shapes must be positive";
    { max_shapes
    ; aggregates = Hashtbl.create (module String)
    ; overflow_calls = 0
    ; overflow_seconds = 0.
    }
  ;;

  let option_key = function
    | None -> "-"
    | Some value -> Int.to_string (String.length value) ^ ":" ^ value
  ;;

  let key (event : Profile.event) =
    String.concat
      ~sep:"|"
      [ option_key event.name
      ; Profile.operation_tag event.operation
      ; option_key event.fingerprint
      ]
  ;;

  let seconds = Option.value ~default:0.

  let add event aggregate =
    let durations = event.Profile.durations in
    aggregate.calls <- aggregate.calls + 1;
    aggregate.failures
    <- (aggregate.failures
        +
        match event.outcome with
        | Succeeded -> 0
        | Failed _ -> 1);
    aggregate.rows <- aggregate.rows + Option.value event.row_count ~default:0;
    aggregate.prepare_seconds <- aggregate.prepare_seconds +. seconds durations.prepare;
    aggregate.database_seconds <- aggregate.database_seconds +. seconds durations.database;
    aggregate.decode_seconds <- aggregate.decode_seconds +. seconds durations.decode;
    aggregate.total_seconds <- aggregate.total_seconds +. durations.total;
    aggregate.max_prepare_seconds
    <- Float.max aggregate.max_prepare_seconds (seconds durations.prepare);
    aggregate.max_database_seconds
    <- Float.max aggregate.max_database_seconds (seconds durations.database);
    aggregate.max_decode_seconds
    <- Float.max aggregate.max_decode_seconds (seconds durations.decode);
    aggregate.max_total_seconds <- Float.max aggregate.max_total_seconds durations.total;
    aggregate.parameter_count
    <- Option.first_some aggregate.parameter_count event.parameter_count
  ;;

  let record profiler event =
    let key = key event in
    match Hashtbl.find profiler.aggregates key with
    | Some aggregate -> add event aggregate
    | None when Hashtbl.length profiler.aggregates < profiler.max_shapes ->
      let aggregate =
        { name = event.name
        ; operation = event.operation
        ; fingerprint = event.fingerprint
        ; parameter_count = event.parameter_count
        ; calls = 0
        ; failures = 0
        ; rows = 0
        ; prepare_seconds = 0.
        ; database_seconds = 0.
        ; decode_seconds = 0.
        ; total_seconds = 0.
        ; max_prepare_seconds = 0.
        ; max_database_seconds = 0.
        ; max_decode_seconds = 0.
        ; max_total_seconds = 0.
        }
      in
      add event aggregate;
      Hashtbl.set profiler.aggregates ~key ~data:aggregate
    | None ->
      profiler.overflow_calls <- profiler.overflow_calls + 1;
      profiler.overflow_seconds <- profiler.overflow_seconds +. event.durations.total
  ;;

  let observer profiler event = record profiler event

  let entry (aggregate : aggregate) : entry =
    { name = aggregate.name
    ; operation = aggregate.operation
    ; fingerprint = aggregate.fingerprint
    ; parameter_count = aggregate.parameter_count
    ; calls = aggregate.calls
    ; failures = aggregate.failures
    ; rows = aggregate.rows
    ; prepare_seconds = aggregate.prepare_seconds
    ; database_seconds = aggregate.database_seconds
    ; decode_seconds = aggregate.decode_seconds
    ; total_seconds = aggregate.total_seconds
    ; max_prepare_seconds = aggregate.max_prepare_seconds
    ; max_database_seconds = aggregate.max_database_seconds
    ; max_decode_seconds = aggregate.max_decode_seconds
    ; max_total_seconds = aggregate.max_total_seconds
    }
  ;;

  let local_seconds (entry : entry) = entry.prepare_seconds

  let snapshot ?(limit = 20) profiler =
    if limit < 0 then
      Stdlib.invalid_arg "Profiler.snapshot: limit must be non-negative";
    let entries =
      Hashtbl.data profiler.aggregates
      |> List.map ~f:entry
      |> List.sort ~compare:(fun left right ->
        Float.compare (local_seconds right) (local_seconds left))
      |> Fn.flip List.take limit
    in
    { entries
    ; overflow_calls = profiler.overflow_calls
    ; overflow_seconds = profiler.overflow_seconds
    }
  ;;

  let reset profiler =
    Hashtbl.clear profiler.aggregates;
    profiler.overflow_calls <- 0;
    profiler.overflow_seconds <- 0.
  ;;

  let snapshot_and_reset ?limit profiler =
    let snapshot = snapshot ?limit profiler in
    reset profiler;
    snapshot
  ;;

  let pp formatter snapshot =
    Stdlib.Format.fprintf
      formatter
      "%-24s %-10s %8s %7s %7s %9s %10s %10s %10s %9s %s@."
      "query"
      "operation"
      "calls"
      "errors"
      "params"
      "rows"
      "prepare"
      "database"
      "decode"
      "local%"
      "fingerprint";
    List.iter snapshot.entries ~f:(fun entry ->
      let local = local_seconds entry in
      let local_percent =
        if Float.(entry.total_seconds > 0.) then
          local /. entry.total_seconds *. 100.
        else
          0.
      in
      Stdlib.Format.fprintf
        formatter
        "%-24s %-10s %8d %7d %7s %9d %10.6f %10.6f %10.6f %8.2f%% %s@."
        (Option.value entry.name ~default:"-")
        (Profile.operation_to_string entry.operation)
        entry.calls
        entry.failures
        (Option.value_map entry.parameter_count ~default:"-" ~f:Int.to_string)
        entry.rows
        entry.prepare_seconds
        entry.database_seconds
        entry.decode_seconds
        local_percent
        (Option.value entry.fingerprint ~default:"-"));
    if snapshot.overflow_calls > 0 then
      Stdlib.Format.fprintf
        formatter
        "overflow: %d calls, %.6fs total@."
        snapshot.overflow_calls
        snapshot.overflow_seconds
  ;;
end

let dialect_of_caqti = function
  | T.Dialect.Pgsql _ -> Ok Typed_sql.Dialect.Postgresql
  | T.Dialect.Sqlite _ -> Ok Typed_sql.Dialect.Sqlite
  | T.Dialect.Mysql _ -> Error (Unsupported_dialect "mysql")
  | T.Dialect.Unknown _ -> Error (Unsupported_dialect "unknown")
  | _ -> Error (Unsupported_dialect "unregistered")
;;

type 'a caqti_codec =
  | Caqti_codec :
      { row_type : 'repr T.Row_type.t
      ; encode : 'a -> ('repr, string) Result.t
      ; decode : 'repr -> ('a, string) Result.t
      }
      -> 'a caqti_codec

let rec caqti_codec
  : type a.
    parameter_dialect:Typed_sql.Dialect.t option
    -> a Typed_sql_backend.Db_type.t
    -> a caqti_codec
  =
  fun ~parameter_dialect db_type ->
  match Typed_sql_backend.Db_type.view db_type with
  | Bool ->
    Caqti_codec
      { row_type = T.Row_type.bool; encode = Result.return; decode = Result.return }
  | Int ->
    if Option.is_none parameter_dialect then
      Caqti_codec
        { row_type = T.Row_type.int64
        ; encode = (fun value -> Ok (Int64.of_int value))
        ; decode =
            (fun value ->
              match Int64.to_int32 value with
              | None -> Error "integer is outside the signed 32-bit range"
              | Some value -> Ok (Int32.to_int_exn value))
        }
    else
      Caqti_codec
        { row_type = T.Row_type.int32
        ; encode =
            (fun value ->
              match Int32.of_int value with
              | None -> Error "integer is outside the signed 32-bit range"
              | Some value -> Ok value)
        ; decode = (fun value -> Ok (Int32.to_int_exn value))
        }
  | Int64 ->
    Caqti_codec
      { row_type = T.Row_type.int64; encode = Result.return; decode = Result.return }
  | Float ->
    Caqti_codec
      { row_type = T.Row_type.float; encode = Result.return; decode = Result.return }
  | Numeric ->
    Caqti_codec
      { row_type =
          T.Row_type.enum
            ~encode:Typed_sql_backend.Decimal.to_string
            ~decode:(fun value ->
              match Typed_sql_backend.Decimal.of_string value with
              | Some decimal -> Ok decimal
              | None -> Error ("invalid numeric: " ^ value))
            "numeric"
      ; encode = Result.return
      ; decode = Result.return
      }
  | Text ->
    Caqti_codec
      { row_type = T.Row_type.string; encode = Result.return; decode = Result.return }
  | Bytes ->
    Caqti_codec
      { row_type = T.Row_type.octets
      ; encode = (fun value -> Ok (Stdlib.Bytes.to_string value))
      ; decode = (fun value -> Ok (Stdlib.Bytes.of_string value))
      }
  | Date ->
    Caqti_codec
      { row_type = T.Row_type.pdate; encode = Result.return; decode = Result.return }
  | Timestamp ->
    Caqti_codec
      { row_type = T.Row_type.ptime
      ; encode =
          (fun t ->
            let open Result.Let_syntax in
            let%bind us = Typed_sql.Epoch.to_microseconds t in
            match parameter_dialect with
            | Some Sqlite ->
              (* Caqti's SQLite driver writes Ptime with three fractional digits. *)
              let%map _ = Typed_sql.Epoch.milliseconds_of_microseconds us in
              t
            | Some Postgresql | None -> Ok t)
      ; decode = Result.return
      }
  | Uuid ->
    Caqti_codec
      { row_type =
          T.Row_type.enum
            ~encode:Fn.id
            ~decode:(fun value ->
              match Typed_sql.Uuid.of_string value with
              | Some uuid -> Ok (Typed_sql.Uuid.to_string uuid)
              | None -> Error ("invalid UUID: " ^ value))
            "uuid"
      ; encode = Result.return
      ; decode = Result.return
      }
  | Named { repr; _ } -> caqti_codec ~parameter_dialect repr
  | Array { encode; decode } ->
    Caqti_codec { row_type = T.Row_type.string; encode; decode }
  | Option db_type ->
    (match caqti_codec ~parameter_dialect db_type with
     | Caqti_codec codec ->
       Caqti_codec
         { row_type = T.Row_type.option codec.row_type
         ; encode =
             (function
               | None -> Ok None
               | Some value -> Result.map (codec.encode value) ~f:Option.some)
         ; decode =
             (function
               | None -> Ok None
               | Some value -> Result.map (codec.decode value) ~f:Option.some)
         })
  | Map { repr; encode; decode; _ } ->
    (match caqti_codec ~parameter_dialect repr with
     | Caqti_codec repr_codec ->
       Caqti_codec
         { row_type = repr_codec.row_type
         ; encode =
             (fun value ->
               let open Result.Let_syntax in
               let%bind repr = encode value in
               repr_codec.encode repr)
         ; decode =
             (fun raw ->
               let open Result.Let_syntax in
               let%bind repr = repr_codec.decode raw in
               decode repr)
         })
;;

type packed_parameters =
  | Parameters :
      { row_type : 'parameters T.Row_type.t
      ; value : 'parameters
      }
      -> packed_parameters

let pack_parameters ~dialect parameters =
  List.fold
    parameters
    ~init:(Ok (Parameters { row_type = T.Row_type.unit; value = () }))
    ~f:(fun result (Typed_sql_backend.Db_type.Value (db_type, value)) ->
      let open Result.Let_syntax in
      let%bind (Parameters packed) = result in
      let (Caqti_codec codec) = caqti_codec ~parameter_dialect:(Some dialect) db_type in
      let%map value =
        codec.encode value |> Result.map_error ~f:(fun message -> Codec message)
      in
      Parameters
        { row_type = T.Row_type.t2 packed.row_type codec.row_type
        ; value = packed.value, value
        })
;;

type 'result projection_row =
  | Projection_row :
      { row_type : 'raw T.Row_type.t
      ; decode : 'raw -> ('result, error) Result.t
      }
      -> 'result projection_row

module Projection_decoder = Typed_sql_backend.Projection.Make (struct
    type 'a t = 'a projection_row

    include Applicative.Make_using_map2 (struct
        type nonrec 'a t = 'a t

        let return value =
          Projection_row { row_type = T.Row_type.unit; decode = (fun () -> Ok value) }
        ;;

        let map (Projection_row row) ~f =
          Projection_row
            { row_type = row.row_type
            ; decode = (fun raw -> Result.map (row.decode raw) ~f)
            }
        ;;

        let map2 (Projection_row left) (Projection_row right) ~f =
          Projection_row
            { row_type = T.Row_type.t2 left.row_type right.row_type
            ; decode =
                (fun (a, b) ->
                  let open Result.Let_syntax in
                  let%bind a = left.decode a in
                  let%map b = right.decode b in
                  f a b)
            }
        ;;

        let map = `Custom map
      end)

    let field db_type =
      match caqti_codec ~parameter_dialect:None db_type with
      | Caqti_codec codec ->
        Projection_row
          { row_type = codec.row_type
          ; decode =
              (fun raw ->
                codec.decode raw |> Result.map_error ~f:(fun message -> Codec message))
          }
    ;;
  end)

let projection_row = Projection_decoder.run

let caqti_query template =
  Typed_sql_backend.Template.map template ~text:T.Query.lit ~param:T.Query.param
  |> T.Query.concat
;;

let classify_caqti_error (error : Caqti.Error.t) =
  let constraint_kind = function
    | `Unique_violation -> Some Unique
    | `Foreign_key_violation -> Some Foreign_key
    | `Not_null_violation -> Some Not_null
    | `Check_violation -> Some Check
    | `Restrict_violation -> Some Restrict
    | `Exclusion_violation -> Some Exclusion
    | `Integrity_constraint_violation__don't_match -> Some Other
    | _ -> None
  in
  let cause =
    match error with
    | (`Request_failed _ | `Response_failed _) as error -> Some (Caqti.Error.cause error)
    | _ -> None
  in
  match Option.bind cause ~f:constraint_kind with
  | Some kind ->
    Constraint_violation { kind; message = Caqti.Error.show error; cause = error }
  | None -> Caqti error
;;

let map_caqti_error result =
  Result.map_error result ~f:(fun error -> classify_caqti_error (error :> Caqti.Error.t))
;;

module Error = struct
  type t = error

  let constraint_violation = function
    | Constraint_violation { kind; message; _ } ->
      Some (Typed_sql.Constraint_error.create ~kind ~message ())
    | _ -> None
  ;;

  let is_constraint_violation
        ?kind
        ?constraint_name
        ?schema_name
        ?table_name
        ?column_name
        error
    =
    Option.value_map
      (constraint_violation error)
      ~default:false
      ~f:
        (Typed_sql.Constraint_error.matches
           ?kind
           ?constraint_name
           ?schema_name
           ?table_name
           ?column_name)
  ;;

  let rec cause = function
    | Rollback_failed { error; _ } -> cause error
    | Constraint_violation { cause; _ } | Caqti cause -> Some cause
    | _ -> None
  ;;

  let to_string = error_to_string
  let pp = pp_error
end

type trace =
  { observer : Profile.observer
  ; name : string option
  ; mutable operation : Profile.operation
  ; started : float
  ; mutable dialect : Typed_sql.Dialect.t option
  ; mutable fingerprint : string option
  ; mutable parameter_count : int option
  ; mutable prepare_seconds : float option
  ; mutable database_seconds : float option
  ; mutable decode_seconds : float option
  ; mutable finished : bool
  }

let now () = Unix.gettimeofday ()
let elapsed started = Float.max 0. (now () -. started)

let time_sync trace ~set f =
  match trace with
  | None -> f ()
  | Some trace ->
    let started = now () in
    (match f () with
     | value ->
       set trace (Some (elapsed started));
       value
     | exception error ->
       set trace (Some (elapsed started));
       raise error)
;;

let time_lwt trace ~set f =
  match trace with
  | None -> f ()
  | Some trace ->
    let started = now () in
    Lwt.try_bind
      f
      (fun value ->
         set trace (Some (elapsed started));
         Lwt.return value)
      (fun error ->
         set trace (Some (elapsed started));
         Lwt.fail error)
;;

let emit trace ~outcome ~row_count =
  match trace with
  | None -> ()
  | Some trace when trace.finished -> ()
  | Some trace ->
    trace.finished <- true;
    let event : Profile.event =
      { name = trace.name
      ; operation = trace.operation
      ; dialect = trace.dialect
      ; fingerprint = trace.fingerprint
      ; parameter_count = trace.parameter_count
      ; row_count
      ; outcome
      ; durations =
          { prepare = trace.prepare_seconds
          ; database = trace.database_seconds
          ; decode = trace.decode_seconds
          ; total = elapsed trace.started
          }
      }
    in
    (try trace.observer event with
     | _ -> ())
;;

let complete trace ~outcome ~row_count result =
  emit trace ~outcome ~row_count;
  Lwt.return result
;;

let with_trace ?observer ?name operation f =
  match observer with
  | None -> f None
  | Some observer ->
    let trace =
      { observer
      ; name
      ; operation
      ; started = now ()
      ; dialect = None
      ; fingerprint = None
      ; parameter_count = None
      ; prepare_seconds = None
      ; database_seconds = None
      ; decode_seconds = None
      ; finished = false
      }
    in
    Lwt.catch
      (fun () -> f (Some trace))
      (fun error ->
         let failure =
           match error with
           | Lwt.Canceled -> Profile.Cancelled
           | _ -> Profile.Raised
         in
         emit (Some trace) ~outcome:(Failed failure) ~row_count:None;
         Lwt.fail error)
;;

let set_prepare trace value = trace.prepare_seconds <- value
let set_database trace value = trace.database_seconds <- value
let set_decode trace value = trace.decode_seconds <- value

let add_prepare trace value =
  trace.prepare_seconds
  <- Some
       (Option.value trace.prepare_seconds ~default:0. +. Option.value value ~default:0.)
;;

let fingerprint shape =
  Typed_sql_backend.Shape.to_string shape |> Stdlib.Digest.string |> Stdlib.Digest.to_hex
;;

let describe_query trace compiled =
  Option.iter trace ~f:(fun trace ->
    trace.dialect <- Some (Typed_sql_backend.Compiled_query.dialect compiled);
    trace.fingerprint
    <- Some (fingerprint (Typed_sql_backend.Compiled_query.shape compiled));
    trace.parameter_count
    <- Some (List.length (Typed_sql_backend.Compiled_query.parameters compiled)))
;;

let describe_command trace compiled =
  Option.iter trace ~f:(fun trace ->
    trace.dialect <- Some (Typed_sql_backend.Compiled_command.dialect compiled);
    trace.fingerprint
    <- Some (fingerprint (Typed_sql_backend.Compiled_command.shape compiled));
    trace.parameter_count
    <- Some (List.length (Typed_sql_backend.Compiled_command.parameters compiled)))
;;

let run_fetch_compiled trace ~conn compiled =
  let module Connection = (val conn : Caqti_lwt.CONNECTION) in
  describe_query trace compiled;
  match
    time_sync trace ~set:add_prepare (fun () ->
      pack_parameters
        ~dialect:(Typed_sql_backend.Compiled_query.dialect compiled)
        (Typed_sql_backend.Compiled_query.parameters compiled))
  with
  | Error error -> complete trace ~outcome:(Failed Encode) ~row_count:None (Error error)
  | Ok (Parameters parameters) ->
    (match
       time_sync trace ~set:add_prepare (fun () ->
         projection_row (Typed_sql_backend.Compiled_query.projection compiled))
     with
     | Projection_row row ->
       let request_type = T.Request_type.Infix.(parameters.row_type -->* row.row_type) in
       let request =
         time_sync trace ~set:add_prepare (fun () ->
           let query = caqti_query (Typed_sql_backend.Compiled_query.template compiled) in
           T.Request.create T.Request.Dynamic request_type (fun _ -> query))
       in
       let open Lwt.Syntax in
       let* result =
         time_lwt trace ~set:set_database (fun () ->
           Connection.collect_list request parameters.value)
       in
       (match map_caqti_error result with
        | Error error ->
          complete trace ~outcome:(Failed Database) ~row_count:None (Error error)
        | Ok rows ->
          let row_count = List.length rows in
          let result =
            time_sync trace ~set:set_decode (fun () ->
              Result.all (List.map rows ~f:row.decode))
          in
          (match result with
           | Ok rows ->
             complete trace ~outcome:Succeeded ~row_count:(Some row_count) (Ok rows)
           | Error error ->
             complete
               trace
               ~outcome:(Failed Decode)
               ~row_count:(Some row_count)
               (Error error))))
;;

let run_fetch_one_compiled trace ~conn compiled =
  let module Connection = (val conn : Caqti_lwt.CONNECTION) in
  describe_query trace compiled;
  match
    time_sync trace ~set:add_prepare (fun () ->
      pack_parameters
        ~dialect:(Typed_sql_backend.Compiled_query.dialect compiled)
        (Typed_sql_backend.Compiled_query.parameters compiled))
  with
  | Error error -> complete trace ~outcome:(Failed Encode) ~row_count:None (Error error)
  | Ok (Parameters parameters) ->
    (match
       time_sync trace ~set:add_prepare (fun () ->
         projection_row (Typed_sql_backend.Compiled_query.projection compiled))
     with
     | Projection_row row ->
       let request_type = T.Request_type.Infix.(parameters.row_type -->! row.row_type) in
       let request =
         time_sync trace ~set:add_prepare (fun () ->
           let query = caqti_query (Typed_sql_backend.Compiled_query.template compiled) in
           T.Request.create T.Request.Dynamic request_type (fun _ -> query))
       in
       let open Lwt.Syntax in
       let* result =
         time_lwt trace ~set:set_database (fun () ->
           Connection.find request parameters.value)
       in
       (match map_caqti_error result with
        | Error error ->
          complete trace ~outcome:(Failed Database) ~row_count:None (Error error)
        | Ok raw ->
          let result = time_sync trace ~set:set_decode (fun () -> row.decode raw) in
          (match result with
           | Ok row -> complete trace ~outcome:Succeeded ~row_count:(Some 1) (Ok row)
           | Error error ->
             complete trace ~outcome:(Failed Decode) ~row_count:(Some 1) (Error error))))
;;

let run_fetch_opt_compiled trace ~conn compiled =
  let module Connection = (val conn : Caqti_lwt.CONNECTION) in
  describe_query trace compiled;
  match
    time_sync trace ~set:add_prepare (fun () ->
      pack_parameters
        ~dialect:(Typed_sql_backend.Compiled_query.dialect compiled)
        (Typed_sql_backend.Compiled_query.parameters compiled))
  with
  | Error error -> complete trace ~outcome:(Failed Encode) ~row_count:None (Error error)
  | Ok (Parameters parameters) ->
    (match
       time_sync trace ~set:add_prepare (fun () ->
         projection_row (Typed_sql_backend.Compiled_query.projection compiled))
     with
     | Projection_row row ->
       let request_type = T.Request_type.Infix.(parameters.row_type -->? row.row_type) in
       let request =
         time_sync trace ~set:add_prepare (fun () ->
           let query = caqti_query (Typed_sql_backend.Compiled_query.template compiled) in
           T.Request.create T.Request.Dynamic request_type (fun _ -> query))
       in
       let open Lwt.Syntax in
       let* result =
         time_lwt trace ~set:set_database (fun () ->
           Connection.find_opt request parameters.value)
       in
       (match map_caqti_error result with
        | Error error ->
          complete trace ~outcome:(Failed Database) ~row_count:None (Error error)
        | Ok None -> complete trace ~outcome:Succeeded ~row_count:(Some 0) (Ok None)
        | Ok (Some raw) ->
          let result = time_sync trace ~set:set_decode (fun () -> row.decode raw) in
          (match result with
           | Ok row ->
             complete trace ~outcome:Succeeded ~row_count:(Some 1) (Ok (Some row))
           | Error error ->
             complete trace ~outcome:(Failed Decode) ~row_count:(Some 1) (Error error))))
;;

let run_execute_compiled trace ~conn compiled =
  let module Connection = (val conn : Caqti_lwt.CONNECTION) in
  describe_command trace compiled;
  match
    time_sync trace ~set:add_prepare (fun () ->
      pack_parameters
        ~dialect:(Typed_sql_backend.Compiled_command.dialect compiled)
        (Typed_sql_backend.Compiled_command.parameters compiled))
  with
  | Error error -> complete trace ~outcome:(Failed Encode) ~row_count:None (Error error)
  | Ok (Parameters parameters) ->
    let request_type = T.Request_type.Infix.(parameters.row_type -->. T.Row_type.unit) in
    let request =
      time_sync trace ~set:add_prepare (fun () ->
        let query = caqti_query (Typed_sql_backend.Compiled_command.template compiled) in
        T.Request.create T.Request.Dynamic request_type (fun _ -> query))
    in
    let open Lwt.Syntax in
    let* result =
      time_lwt trace ~set:set_database (fun () ->
        Connection.exec_with_affected_count request parameters.value)
    in
    (match result with
     | Ok count ->
       complete
         trace
         ~outcome:Succeeded
         ~row_count:(Some count)
         (Ok (Typed_sql.Affected_rows.Known count))
     | Error `Unsupported ->
       complete
         trace
         ~outcome:Succeeded
         ~row_count:None
         (Ok Typed_sql.Affected_rows.Unknown)
     | Error (#Caqti.Error.t as error) ->
       complete
         trace
         ~outcome:(Failed Database)
         ~row_count:None
         (Error (classify_caqti_error (error :> Caqti.Error.t))))
;;

let run
  : type input output requirements.
    ?observer:Profile.observer
    -> ?name:string
    -> conn:Caqti_lwt.connection
    -> (input, output, requirements) Typed_sql.Statement.t
    -> input
    -> (output, error) Result.t Lwt.t
  =
  fun ?observer ?name ~conn statement input ->
  let module Connection = (val conn : Caqti_lwt.CONNECTION) in
  with_trace ?observer ?name Resolve (fun trace ->
    ((match dialect_of_caqti Connection.dialect with
      | Error error ->
        complete trace ~outcome:(Failed Dialect) ~row_count:None (Error error)
      | Ok dialect ->
        Option.iter trace ~f:(fun trace -> trace.dialect <- Some dialect);
        (match
           time_sync trace ~set:set_prepare (fun () ->
             Typed_sql_backend.Statement.resolve ~dialect input statement)
         with
         | Error (Typed_sql_backend.Statement.Compilation error) ->
           complete
             trace
             ~outcome:(Failed Compile)
             ~row_count:None
             (Error (Compile error))
         | Error Typed_sql_backend.Statement.Dialect_mismatch ->
           let expected =
             match dialect with
             | Typed_sql.Dialect.Postgresql -> Typed_sql.Dialect.Sqlite
             | Typed_sql.Dialect.Sqlite -> Typed_sql.Dialect.Postgresql
           in
           complete
             trace
             ~outcome:(Failed Dialect)
             ~row_count:None
             (Error (Dialect_mismatch { expected; connection = dialect }))
         | Error (Typed_sql_backend.Statement.Binding error) ->
           complete
             trace
             ~outcome:(Failed Parameter)
             ~row_count:None
             (Error (Parameter error))
         | Ok (Typed_sql_backend.Statement.Query_execution { cardinality; compiled }) ->
           (match cardinality with
            | Typed_sql_backend.Statement.Many ->
              Option.iter trace ~f:(fun trace -> trace.operation <- Fetch);
              run_fetch_compiled trace ~conn compiled
            | Typed_sql_backend.Statement.One ->
              Option.iter trace ~f:(fun trace -> trace.operation <- Fetch_one);
              run_fetch_one_compiled trace ~conn compiled
            | Typed_sql_backend.Statement.Optional ->
              Option.iter trace ~f:(fun trace -> trace.operation <- Fetch_opt);
              run_fetch_opt_compiled trace ~conn compiled)
         | Ok (Typed_sql_backend.Statement.Command_execution compiled) ->
           Option.iter trace ~f:(fun trace -> trace.operation <- Execute);
           run_execute_compiled trace ~conn compiled))
     : (output, error) Result.t Lwt.t))
;;

let transaction ~conn ~f =
  let module Connection = (val conn : Caqti_lwt.CONNECTION) in
  let map_transaction_error result = Lwt.map map_caqti_error result in
  let open Lwt.Syntax in
  let* started = map_transaction_error (Connection.start ()) in
  match started with
  | Error error -> Lwt.return (Error error)
  | Ok () ->
    Lwt.catch
      (fun () ->
         let* result = f conn in
         match result with
         | Ok value ->
           let* committed = map_transaction_error (Connection.commit ()) in
           (match committed with
            | Ok () -> Lwt.return (Ok value)
            | Error error ->
              let* rolled_back = map_transaction_error (Connection.rollback ()) in
              Lwt.return
                (match rolled_back with
                 | Ok () -> Error error
                 | Error rollback_error ->
                   Error (Rollback_failed { error; rollback_error })))
         | Error error ->
           let* rolled_back = map_transaction_error (Connection.rollback ()) in
           (match rolled_back with
            | Ok () -> Lwt.return (Error error)
            | Error rollback_error ->
              Lwt.return (Error (Rollback_failed { error; rollback_error }))))
      (fun exn ->
         Lwt.catch
           (fun () ->
              let* _ = Connection.rollback () in
              Lwt.fail exn)
           (fun _ -> Lwt.fail exn))
;;
