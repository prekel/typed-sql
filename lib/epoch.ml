open! Base

let day_us = 86_400_000_000L
let ps_per_us = 1_000_000L
let out_of_range = Error "timestamp outside years 0001..9999"

(* Ptime normalizes even negative spans to a non-negative fraction of a day. *)
let of_microseconds us =
  let days = Int64.(us /% day_us) in
  let days = Int64.to_int_exn days in
  let ps = Int64.(us % day_us * ps_per_us) in
  match Option.bind (Ptime.Span.of_d_ps (days, ps)) ~f:Ptime.of_span with
  | Some t when Int.(Ptime.to_year t > 0) -> Ok t
  | _ -> out_of_range
;;

let to_microseconds t =
  let days, ps = Ptime.Span.to_d_ps (Ptime.to_span t) in
  if Int.(Ptime.to_year t = 0) then
    out_of_range
  else if Int64.(ps % ps_per_us <> 0L) then
    Error "sub-microsecond precision"
  else
    Ok Int64.((of_int days * day_us) + (ps / ps_per_us))
;;

let microseconds_of_milliseconds ms =
  if Int64.(ms < min_value / 1000L || ms > max_value / 1000L) then
    Error "epoch milliseconds overflow"
  else
    Ok Int64.(ms * 1000L)
;;

let milliseconds_of_microseconds us =
  if Int64.(us % 1000L <> 0L) then
    Error "not a whole millisecond"
  else
    Ok Int64.(us / 1000L)
;;

let millisecond_range ~first ~last =
  let open Result.Let_syntax in
  if Int64.(first > last) then
    Error "inverted millisecond range"
  else if Int64.(last = max_value) then
    Error "epoch milliseconds overflow"
  else (
    let%bind start = microseconds_of_milliseconds first in
    let%bind stop = microseconds_of_milliseconds Int64.(last + 1L) in
    let%bind _ = of_microseconds start in
    let%map _ = of_microseconds stop in
    start, stop)
;;

let local_utc_of_microseconds us =
  let open Result.Let_syntax in
  let%bind t = of_microseconds us in
  let _, ((hour, minute, second), _) = Ptime.to_date_time ~tz_offset_s:0 t in
  Local_timestamp.create
    ~date:(Date.of_ptime t)
    ~hour
    ~minute
    ~second
    ~microsecond:(Int64.to_int_exn Int64.(us % 1_000_000L))
;;

let microseconds_of_local_utc t =
  let open Result.Let_syntax in
  let open Local_timestamp in
  let%map midnight = to_microseconds (Date.to_ptime (date t)) in
  let seconds = (hour t * 3600) + (minute t * 60) + second t in
  Int64.(midnight + (of_int seconds * 1_000_000L) + of_int (microsecond t))
;;
