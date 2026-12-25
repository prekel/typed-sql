open! Base
open Typed_sql

let%test_module "Unix microseconds" =
  (module struct
    let lower = -62_135_596_800_000_000L
    let upper = 253_402_300_799_999_999L

    let%test_unit "calendar and instant round trips include negative days and both bounds"
      =
      List.iter [ lower; -86_400_000_001L; -1L; 0L; 1L; upper ] ~f:(fun us ->
        let check codec =
          let encoded =
            Db_type.Postgresql.encode_text codec us |> Result.ok_or_failwith
          in
          let decoded =
            Db_type.Postgresql.decode_text codec encoded |> Result.ok_or_failwith
          in
          assert (Int64.(decoded = us))
        in
        check Epoch.Timestamptz.db_type;
        check Epoch.Local_utc.db_type)
    ;;

    let%test "out of range timestamps" =
      List.for_all
        [ Int64.min_value; Int64.(lower - 1L); Int64.(upper + 1L); Int64.max_value ]
        ~f:(fun us -> Result.is_error (Epoch.of_microseconds us))
    ;;

    let%test "year zero cannot be encoded" =
      Result.is_error (Epoch.to_microseconds Ptime.min)
    ;;

    let%test "offset and fractional seconds" =
      match
        Db_type.Postgresql.decode_text
          Epoch.Timestamptz.db_type
          "1970-01-01 05:29:59.999999+05:30"
      with
      | Ok -1L -> true
      | _ -> false
    ;;

    let%test "reject sub-microsecond timestamps" =
      let t =
        Ptime.Span.of_d_ps (0, 1L)
        |> Option.value_exn
        |> Ptime.of_span
        |> Option.value_exn
      in
      Result.is_error (Db_type.Postgresql.encode_text Db_type.timestamp t)
    ;;
  end)
;;

let%test "whole negative milliseconds" =
  match Epoch.milliseconds_of_microseconds (-1000L) with
  | Ok -1L -> true
  | _ -> false
;;

let%test "no rounding" =
  List.for_all [ -1L; 1L; 1001L ] ~f:(fun us ->
    Result.is_error (Epoch.milliseconds_of_microseconds us))
;;

let%test "millisecond multiplication cannot wrap" =
  List.for_all
    [ Int64.min_value; Int64.max_value; -9_223_372_036_854_776L; 9_223_372_036_854_776L ]
    ~f:(fun ms -> Result.is_error (Epoch.microseconds_of_milliseconds ms))
;;

let%test "inclusive millisecond endpoints" =
  match Epoch.millisecond_range ~first:(-2L) ~last:1L with
  | Ok (-2000L, 2000L) -> true
  | _ -> false
;;

let%test "reject inverted ranges" =
  Result.is_error (Epoch.millisecond_range ~first:1L ~last:0L)
;;

let%test "reject unrepresentable exclusive endpoints" =
  List.for_all
    [ Int64.max_value; 9_223_372_036_854_775L; 253_402_300_799_999L ]
    ~f:(fun last -> Result.is_error (Epoch.millisecond_range ~first:0L ~last))
;;

let%test "text cannot hide a fractional remainder below picosecond precision" =
  Result.is_error
    (Db_type.Postgresql.decode_text
       Db_type.timestamp
       "1970-01-01T00:00:00.0000000000001Z")
;;

let%test "text transport preserves all six digits for array elements" =
  let typ = Db_type.Postgresql.array_list Epoch.Timestamptz.db_type in
  let values = [ -1L; 1L; 123456L ] in
  let text = Db_type.Postgresql.encode_text typ values |> Result.ok_or_failwith in
  let actual = Db_type.Postgresql.decode_text typ text |> Result.ok_or_failwith in
  List.equal Int64.equal values actual
;;

let%test "a fractional timestamp still requires an offset" =
  Result.is_error
    (Db_type.Postgresql.decode_text Db_type.timestamp "1970-01-01T00:00:00.0000010")
;;
