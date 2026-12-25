open! Base
open Typed_sql
open Infix

let ( let* ) = Lwt.bind

type runner =
  { exec_sql : string -> unit Lwt.t
  ; run : 'out. (unit, 'out, [ `Postgresql ]) Statement.t -> 'out Lwt.t
  }

type row

let table : row Table.t = Table.v_exn "epoch_samples"
let instant_column = Column.v_exn table "instant" Epoch.Timestamptz.db_type
let wall_column = Column.nullable_v_exn table "wall" Epoch.Local_utc.db_type
let instant row = Expr.column row instant_column
let wall row = Expr.column row wall_column

let insert runner us =
  let statement =
    Statement.command
      ~dialect:Dialect.postgresql
      Insert.(
        into table
        |> values Assignment.[ value instant_column us; value wall_column (Some us) ]
        |> command)
  in
  let* _ = runner.run statement in
  Lwt.return_unit
;;

let check runner predicate expected =
  let statement =
    Statement.query_many
      ~dialect:Dialect.postgresql
      Query.(
        from table
        |> where predicate
        |> order_by instant `Asc
        |> select (fun row -> Projection.pair (instant row) (wall row)))
  in
  let* actual = runner.run statement in
  assert (
    List.equal
      (fun (t, w) (t2, w2) -> Int64.(t = t2) && Option.equal Int64.equal w w2)
      actual
      (List.map expected ~f:(fun us -> us, Some us)));
  Lwt.return_unit
;;

let test runner =
  let* () =
    runner.exec_sql
      "CREATE TEMP TABLE epoch_samples (instant timestamptz(6) NOT NULL, wall timestamp(6), CHECK (instant AT TIME ZONE 'UTC' = wall))"
  in
  let* () = runner.exec_sql "SET TIME ZONE 'Asia/Kathmandu'" in
  let times = [ -1L; 0L; 1L; 999L; 1000L ] in
  let* () = Lwt_list.iter_s (insert runner) times in
  let* () = check runner (fun _ -> Condition.true_) times in
  let* () = runner.exec_sql "SET TIME ZONE 'America/New_York'" in
  let* () = check runner (fun row -> instant row =$ 0L) [ 0L ] in
  let* () = check runner (fun row -> wall row <=$ Some 0L) [ -1L; 0L ] in
  let* () = check runner (fun row -> instant row >=$ 0L) [ 0L; 1L; 999L; 1000L ] in
  let first, stop = Epoch.millisecond_range ~first:0L ~last:0L |> Result.ok_or_failwith in
  let* () =
    check
      runner
      (fun row -> instant row >=$ first &&. (instant row <$ stop))
      [ 0L; 1L; 999L ]
  in
  let* () =
    check
      runner
      (fun row -> wall row >=$ Some first &&. (wall row <$ Some stop))
      [ 0L; 1L; 999L ]
  in
  runner.exec_sql "RESET TIME ZONE"
;;
