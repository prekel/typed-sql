open! Base
open Typed_sql_schema_backend.Schema_dump_options

let dump uri =
  let open Lwt.Syntax in
  let* connection = Caqti_lwt_unix.connect (Uri.of_string uri) in
  match connection with
  | Error error -> Lwt.return (Error (Caqti.Error.show error))
  | Ok conn ->
    let module Connection = (val conn : Caqti_lwt.CONNECTION) in
    Lwt.finalize
      (fun () ->
         let* schema = Typed_sql_schema_caqti_lwt.introspect ~conn in
         Lwt.return
           (Result.map_error schema ~f:Typed_sql_schema_caqti_lwt.error_to_string))
      Connection.disconnect
;;

let () = main ~program:"typed-sql-schema-dump" ~dump:(fun uri -> Lwt_main.run (dump uri))
