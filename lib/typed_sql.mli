open! Base

(** Build typed SELECT, INSERT, UPDATE and DELETE statements without holding a
    connection. Requires 64-bit OCaml with a 63-bit [int]. Static [Statement.t]
    values compile their semantic AST once;
    dynamic statements build and compile one AST for each input. All OCaml
    values are encoded as SQL bind values. *)

(** Validated names for schemas, tables, and columns. *)
module Identifier : sig
  (** A validated, unquoted SQL identifier. Renderers are responsible for
      dialect-specific quoting. *)
  type t [@@deriving sexp_of]

  (** A reason why a string cannot be used as an identifier. *)
  type error =
    [ `Empty (** The identifier contains no characters. *)
    | `Too_long of int (** The identifier exceeds 63 bytes; carries its byte length. *)
    | `Contains_nul
      (** The identifier contains a NUL byte, which SQL quoting cannot preserve
          safely. *)
    ]
  [@@deriving sexp_of]

  (** Validate an unquoted identifier. Quotes and other ordinary characters
      are accepted and escaped later by the renderer. All identifiers are limited
      to 63 bytes, including SQLite descriptors, to prevent PostgreSQL truncation. *)
  val of_string : string -> (t, error) Result.t

  (** Validate an unquoted identifier, raising [Invalid_argument] on failure. *)
  val of_string_exn : string -> t

  (** Return the original unquoted identifier. *)
  val to_string : t -> string

  (** Compare identifiers by their original value. *)
  val equal : t -> t -> bool

  (** Format the original unquoted identifier. *)
  val pp : Formatter.t -> t -> unit

  (** Explain why identifier validation failed. *)
  val error_to_string : error -> string
end

(** Calendar dates without a time of day or time zone. *)
module Date : sig
  (** A validated calendar date; no time-zone or time-of-day component is stored. *)
  type t

  (** Construct a valid proleptic Gregorian date in Ptime's year range
      [0000..9999]. PostgreSQL has no year zero: the supported PostgreSQL
      finite date range for this codec is [0001..9999]. *)
  val of_ymd : year:int -> month:int -> day:int -> t option

  (** Construct a date or raise [Invalid_argument] when its components are not
      a valid calendar date. *)
  val of_ymd_exn : year:int -> month:int -> day:int -> t

  (** Return [(year, month, day)]. *)
  val to_ymd : t -> int * int * int

  (** Parse the exact ISO 8601 form [YYYY-MM-DD]. PostgreSQL BC dates,
      years greater than 9999, and [infinity]/[-infinity] are not representable
      by this codec and are rejected on decoding. *)
  val of_string : string -> t option

  (** Format the exact ISO 8601 form [YYYY-MM-DD]. *)
  val to_string : t -> string

  (** Convert an instant to its UTC calendar date. *)
  val of_ptime : Ptime.t -> t

  (** Convert a date to midnight UTC. *)
  val to_ptime : t -> Ptime.t

  (** Compare two calendar dates. *)
  val equal : t -> t -> bool
end

(** Calendar date and time without any time-zone conversion. *)
module Local_timestamp : sig
  (** A validated local date and time with microsecond precision, without a UTC offset. *)
  type t

  (** Construct a local timestamp. Hours must be in [0..23], minutes and
      seconds in [0..59], and microseconds in [0..999999]; invalid components
      return an error. Leap seconds are not represented. *)
  val create
    :  date:Date.t
    -> hour:int
    -> minute:int
    -> second:int
    -> microsecond:int
    -> (t, string) Result.t

  (** Return the calendar date without time-zone conversion. *)
  val date : t -> Date.t

  (** Return the hour in [0..23]. *)
  val hour : t -> int

  (** Return the minute in [0..59]. *)
  val minute : t -> int

  (** Return the second in [0..59]. *)
  val second : t -> int

  (** Return the fractional second in microseconds, in [0..999999]. *)
  val microsecond : t -> int

  (** Parse PostgreSQL ISO DateStyle text, without a time-zone suffix. *)
  val of_string : string -> (t, string) Result.t

  (** Format [YYYY-MM-DD HH:MM:SS], adding six fractional digits when
      the microsecond component is nonzero. No time-zone suffix is emitted. *)
  val to_string : t -> string
end

(** PostgreSQL interval components; months and days are kept distinct. *)
module Interval : sig
  (** Signed month, day and microsecond components; no calendar conversion
      or normalization between these units is performed. *)
  type t

  (** Keep the supplied signed components unchanged. A month is not
      converted to a fixed number of days, nor a day to a fixed duration. *)
  val create : months:int -> days:int -> microseconds:int64 -> t

  (** Return the signed month component. *)
  val months : t -> int

  (** Return the signed day component. *)
  val days : t -> int

  (** Return the signed time component in microseconds. *)
  val microseconds : t -> int64

  (** Parse PostgreSQL's default [postgres] IntervalStyle text. Other
      IntervalStyle settings require an application codec. Reject components
      outside the ranges of [int] months/days or [int64] microseconds. *)
  val of_string : string -> (t, string) Result.t

  (** Format month and day components followed by a signed time component,
      using PostgreSQL [postgres] interval syntax and six fractional digits. *)
  val to_string : t -> string
end

(** Rectangular PostgreSQL arrays with nullable elements and preserved bounds. *)
module Pg_array : sig
  (** A rectangular array in row-major order. Dimensions and lower bounds
      have equal lengths; elements include SQL [NULL] independently of array nullability. *)
  type 'a t

  (** Reject negative dimensions, mismatched element counts, and dimensions
      or bounds whose arithmetic overflows [int]. Empty arrays are canonicalized
      to zero dimensions and zero lower bounds, as in PostgreSQL. *)
  val create
    :  dimensions:int list
    -> lower_bounds:int list
    -> elements:'a option list
    -> ('a t, string) Result.t

  (** Return dimension lengths in outermost-to-innermost order. Empty
      arrays have no dimensions. *)
  val dimensions : 'a t -> int list

  (** Return one SQL lower bound per dimension; bounds need not start at one. *)
  val lower_bounds : 'a t -> int list

  (** Return flattened row-major elements; [None] denotes a SQL [NULL] element. *)
  val elements : 'a t -> 'a option list

  (** Parse PostgreSQL array text with an element decoder. Quoted and escaped
      strings and NULL elements are supported. Non-empty arrays preserve
      dimensions and explicit lower bounds; empty arrays use the canonical
      zero-dimensional representation. *)
  val of_string
    :  decode:(string -> ('a, string) Result.t)
    -> string
    -> ('a t, string) Result.t

  (** Serialize PostgreSQL array text with an element encoder. *)
  val to_string
    :  encode:('a -> (string, string) Result.t)
    -> 'a t
    -> (string, string) Result.t
end

(** Universally unique identifiers in canonical hexadecimal form. *)
module Uuid : sig
  (** A validated UUID stored in lowercase canonical form. *)
  type t

  (** Parse a UUID written as 8-4-4-4-12 hexadecimal digits. Uppercase digits
      are accepted and normalized to lowercase. *)
  val of_string : string -> t option

  (** Parse a UUID or raise [Invalid_argument] when the input is malformed. *)
  val of_string_exn : string -> t

  (** Return the lowercase canonical representation. *)
  val to_string : t -> string

  (** Compare two UUID values. *)
  val equal : t -> t -> bool
end

(** Exact PostgreSQL [numeric] value. Finite values are compared by value,
    without preserving input scale; [NaN] compares equal to [NaN]. *)
module Decimal : sig
  (** An exact finite decimal or PostgreSQL special numeric value.
      Construction does not round through an OCaml floating-point value. *)
  type t

  (** Parse finite decimal or exponent notation, [NaN], or signed [Infinity].
      Return [None] for malformed input, an overflowing exponent, or a finite
      value too large to format as an OCaml string. *)
  val of_string : string -> t option

  (** Return a normalized decimal without exponent notation, or the canonical
      spelling of a special value. *)
  val to_string : t -> string

  (** Compare exact values, including equal special values. *)
  val equal : t -> t -> bool
end

(** Database representations and application-level codecs. *)
module Db_type : sig
  (** A database representation for an OCaml value. It is independent from any
      execution backend. *)
  type 'a t

  (** SQL boolean represented as an OCaml [bool]. *)
  val bool : bool t

  (** Signed 32-bit SQL integer represented as an OCaml [int]. Adapters reject
      values outside this range for parameters and results. Use [int64] for
      wider integers. *)
  val int : int t

  (** Signed 64-bit SQL integer represented as an OCaml [int64]. Arithmetic
      overflow remains database-dependent; SQLite can promote an intermediate
      result to [REAL], including inside conditions. *)
  val int64 : int64 t

  (** SQL floating-point value represented as an OCaml [float]. *)
  val float : float t

  (** Exact PostgreSQL [numeric]. Expressions using this type are rejected by
      SQLite compilation. *)
  val numeric : Decimal.t t

  (** Evidence that a portable scalar type supports SQL [MIN] and [MAX].
      The witness must match the expression's OCaml value type. *)
  module Orderable : sig
    (** Evidence that an expression type has a supported portable SQL ordering. *)
    type 'a t

    (** Ordered SQL integer represented as [int]. *)
    val int : int t

    (** Ordered SQL integer represented as [int64]. *)
    val int64 : int64 t

    (** Ordered SQL floating-point value. *)
    val float : float t

    (** Ordered SQL text. *)
    val text : string t

    (** Ordered SQL date. *)
    val date : Date.t t

    (** SQLite orders stored timestamp text. For chronological extrema, values
        written outside the adapter must use a consistent UTC representation. *)
    val timestamp : Ptime.t t

    (** Ordered SQL UUID. *)
    val uuid : Uuid.t t
  end

  (** SQL text represented as an OCaml [string]. PostgreSQL [varchar] and
      [bpchar] use the same descriptor; length limits and blank-padding
      semantics remain enforced by PostgreSQL, not by this descriptor. *)
  val text : string t

  (** SQL binary data represented as mutable OCaml [bytes]. *)
  val bytes : bytes t

  (** SQL date represented without a time of day or time zone. PostgreSQL
      values outside finite years [0001..9999] fail adapter decoding. *)
  val date : Date.t t

  (** SQL timestamp with time zone represented as a UTC [Ptime.t]. *)
  val timestamp : Ptime.t t

  (** SQL UUID represented as a validated [Uuid.t]. *)
  val uuid : Uuid.t t

  (** Make a non-null database representation nullable. Compilation rejects
      representations that are already nullable: SQL [NULL] cannot distinguish
      [None] from [Some None]. *)
  val option : 'a t -> 'a option t

  (** Define a domain type through an existing database representation.
      [encode] runs for parameters and [decode] runs for result fields. Their
      error strings are passed to execution adapters. Each call creates a
      distinct codec identity, even when [name] and [repr] are equal. *)
  val map
    :  ?name:string
    -> encode:('b -> ('a, string) Result.t)
    -> decode:('a -> ('b, string) Result.t)
    -> 'a t
    -> 'b t

  (** PostgreSQL representations. [named] retains the SQL type identity while
      [repr] supplies the transport codec. [array] preserves SQL dimensions and
      nullable elements. *)
  module Postgresql : sig
    (** Associate a qualified SQL type identity with a transport codec.
        This does not create or validate a database type; the caller must supply
        a representation accepted by that PostgreSQL type. *)
    val named : schema:Identifier.t -> name:Identifier.t -> 'a t -> 'a t

    (** Elements must have a non-null scalar representation. Compilation rejects
        nested array descriptors and nullable element descriptors. Represent
        multidimensional arrays using dimensions in one [Pg_array.t]. *)
    val array : 'a t -> 'a Pg_array.t t

    (** One-dimensional PostgreSQL arrays represented as lists without [NULL]
        elements. Decoding rejects other dimensions, nonstandard lower bounds,
        and [NULL] elements; use [array] to preserve those properties. The canonical
        zero-dimensional empty array decodes to [[]]. Element restrictions
        are the same as for [array]. Its codec fingerprint differs from [array]
        even when the SQL element type is the same. *)
    val array_list : 'a t -> 'a list t

    (** PostgreSQL text transport for array elements and custom codecs.
        Unsupported result-only or nested optional representations return an
        error. *)
    val encode_text : 'a t -> 'a -> (string, string) Result.t

    (** Decode PostgreSQL text, including array elements. Date and timestamp
        representations require ISO [DateStyle]; intervals require the
        [postgres] [IntervalStyle]. Unsupported values return an error. *)
    val decode_text : 'a t -> string -> ('a, string) Result.t

    (** PostgreSQL [json] transported as JSON text. SQL [NULL] requires an
        outer option descriptor; JSON [null] is an ordinary JSON value. *)
    val json : Yojson.Safe.t t

    (** PostgreSQL [jsonb]. Storage normalization and supported JSON values
        are enforced by PostgreSQL; this descriptor does not preserve JSON text layout. *)
    val jsonb : Yojson.Safe.t t

    (** Timestamp without time zone; text decoding requires ISO [DateStyle]. *)
    val local_timestamp : Local_timestamp.t t

    (** Interval text decoding requires [IntervalStyle = postgres]. *)
    val interval : Interval.t t
  end

  (** Return a diagnostic name. It does not establish codec identity. *)
  val name : 'a t -> string
end

(** Exact Unix epoch conversions for finite years 0001..9999 UTC.
    Calendar conversions explicitly interpret the local clock as UTC. *)
module Epoch : sig
  val of_microseconds : int64 -> (Ptime.t, string) Result.t

  (** Rejects fractional microseconds. *)
  val to_microseconds : Ptime.t -> (int64, string) Result.t

  val local_utc_of_microseconds : int64 -> (Local_timestamp.t, string) Result.t
  val microseconds_of_local_utc : Local_timestamp.t -> (int64, string) Result.t

  (** Checked unit conversion only. Timestamp range is checked by the codec. *)
  val microseconds_of_milliseconds : int64 -> (int64, string) Result.t

  (** Rejects any non-zero remainder, including for negative epochs. *)
  val milliseconds_of_microseconds : int64 -> (int64, string) Result.t

  (** Inclusive whole milliseconds to half-open microsecond bounds.
      Both endpoints must be representable timestamps. *)
  val millisecond_range : first:int64 -> last:int64 -> (int64 * int64, string) Result.t

  (** Type-rule module for [timestamp with time zone]. *)
  module Timestamptz : sig
    type t = int64

    val db_type : t Db_type.t
  end

  (** Type-rule module for [timestamp without time zone] interpreted as UTC. *)
  module Local_utc : sig
    type t = int64

    val db_type : t Db_type.t
  end
end

(** Typed table descriptors. *)
module Table : sig
  (** A table descriptor. The phantom row type distinguishes schemas at compile
      time and is normally declared abstract inside a generated table module. *)
  type 'row t

  (** Construct a table descriptor from validated identifiers. *)
  val v : ?schema:Identifier.t -> Identifier.t -> 'row t

  (** Construct a table descriptor from strings, raising [Invalid_argument]
      when the table or schema name is invalid. *)
  val v_exn : ?schema:string -> string -> 'row t

  (** Return the unqualified table name. *)
  val name : 'row t -> Identifier.t

  (** Return the optional schema qualifier. *)
  val schema : 'row t -> Identifier.t Option.t
end

(** Typed column descriptors owned by a table. *)
module Column : sig
  (** A column tied to a table's phantom row type. ['base] is the non-null SQL
      value type and ['value] is the value read from a regular table reference. *)
  type ('row, 'base, 'value) t

  (** Hide the base type while retaining the row and the type relationship
      between the base descriptor and values read from the column. *)
  type 'row packed = private
    | Required : ('row, 'a, 'a) t -> 'row packed
    | Nullable : ('row, 'a, 'a option) t -> 'row packed

  val pack : ('row, 'base, 'value) t -> 'row packed

  (** Construct a non-nullable column descriptor. *)
  val v : 'row Table.t -> Identifier.t -> 'a Db_type.t -> ('row, 'a, 'a) t

  (** Construct a non-nullable column descriptor from a string, raising
      [Invalid_argument] when the name is invalid. *)
  val v_exn : 'row Table.t -> string -> 'a Db_type.t -> ('row, 'a, 'a) t

  (** Construct a nullable column. Its base database type remains ['a], while
      reads and assignments use ['a option]. *)
  val nullable_v : 'row Table.t -> Identifier.t -> 'a Db_type.t -> ('row, 'a, 'a option) t

  (** Construct a nullable column from a string, raising [Invalid_argument]
      when the name is invalid. *)
  val nullable_v_exn : 'row Table.t -> string -> 'a Db_type.t -> ('row, 'a, 'a option) t

  (** Return the table descriptor that owns the column. *)
  val table : ('row, 'base, 'value) t -> 'row Table.t

  (** Return the unquoted column name. *)
  val name : ('row, 'base, 'value) t -> Identifier.t

  (** Return the non-null database representation, excluding schema
      nullability. *)
  val base_db_type : ('row, 'base, 'value) t -> 'base Db_type.t

  (** Return the representation observed through a regular table reference,
      including schema nullability. *)
  val db_type : ('row, 'base, 'value) t -> 'value Db_type.t
end

(** Query-local references to regular table occurrences. *)
module Table_ref : sig
  (** An occurrence of a table in one query. Values are created by
      [Query.from], [Query.from_values], or a join callback; an escaped
      reference from another query is rejected by the compiler. *)
  type 'row t
end

(** Query-local references to null-extended outer-join occurrences. *)
module Nullable_table_ref : sig
  (** A table occurrence made nullable by an outer join. *)
  type 'row t
end

(** A SELECT known to return exactly one typed SQL expression. Scalar queries
    are embedded with [Expr.scalar_subquery] or membership predicates; execute a
    top-level value through [Result_query] instead. *)
module Scalar_query : sig
  (** A deferred one-column SELECT. Its OCaml value type and dialect
      requirements are retained; scalar embedding may introduce nullability. *)
  type ('a, +'requirements) t
end

(** A validated runtime parameter for [LIMIT] or [OFFSET]. *)
module Pagination_parameter : sig
  (** A runtime integer slot whose value must be non-negative. Validation
      happens when a statement is bound, before database access. *)
  type +'requirements t

  (** A validated nullable runtime parameter for PostgreSQL [LIMIT] or [OFFSET]. *)
  type +'requirements optional
end

(** SQL predicates and boolean composition. *)
module Condition : sig
  (** A predicate using SQL three-valued logic. *)
  type +'requirements t

  (** A predicate that always evaluates to SQL [TRUE]. Normalization removes it
      when it is an identity element. *)
  val true_ : 'requirements t

  (** A predicate that always evaluates to SQL [FALSE]. Normalization folds
      surrounding boolean expressions when possible. *)
  val false_ : 'requirements t

  (** Negate a predicate using SQL [NOT]. *)
  val not_ : 'requirements t -> 'requirements t

  (** Infix composition for SQL predicates. *)
  module Infix : sig
    (** SQL conjunction. *)
    val ( &&. ) : 'requirements t -> 'requirements t -> 'requirements t

    (** SQL disjunction. *)
    val ( ||. ) : 'requirements t -> 'requirements t -> 'requirements t
  end
end

(** Resolve external fields before building a query. *)
module Column_filter : sig
  type error =
    | Unknown_field
    | Invalid_operator
    | Invalid_value of string
    | Unsupported_type of string

  (** Exact, case-sensitive lookup in [fields]. The operators [=], [<>],
      [<], [<=], [>] and [>=] require a value in PostgreSQL text format.
      Booleans support only equality and inequality. [IS NULL] and
      [IS NOT NULL] require a nullable column and no value.
      Scalar maps use their own decoder and the ordering of their SQL
      representation. Arbitrary named types and arrays are unsupported.
      The returned callback can be passed directly to [Query.where]. *)
  val predicate
    :  fields:(string * 'row Column.packed) list
    -> field:string
    -> op:string
    -> value:string option
    -> ('row Table_ref.t -> 'r Condition.t, error) Result.t
end

(** Typed scalar SQL expressions and comparisons. Compilation checks the SQL
    identity of comparison operands, including [IN], [BETWEEN], and scalar
    subqueries. Equal OCaml types do not make distinct named SQL types
    compatible. Nullable wrappers and mapped codec identities do not change
    SQL identity; mismatches report [Compile_error.Mismatched_sql_type]. *)
module Expr : sig
  (** A typed scalar SQL expression. *)
  type ('a, +'requirements) t

  (** Refer to a column from a regular table occurrence. The phantom row type
      prevents using a column declared for another table descriptor. *)
  val column
    :  'row Table_ref.t
    -> ('row, 'base, 'value) Column.t
    -> ('value, 'requirements) t

  (** A column selected through the nullable side of a LEFT JOIN. Existing
      schema nullability is flattened, so the result contains one [option]. *)
  val nullable_column
    :  'row Nullable_table_ref.t
    -> ('row, 'base, 'value) Column.t
    -> ('base option, 'requirements) t

  (** Treat an expression as nullable without changing its SQL. This is useful
      for null checks on a non-nullable expression. *)
  val to_nullable : ('a, 'requirements) t -> ('a option, 'requirements) t

  (** Capture an OCaml constant in the current semantic AST. A static statement
      captures it at definition time; a dynamic statement captures it during
      the current callback invocation. It is sent as a bind value and never
      interpolated into rendered SQL. Runtime input in a static statement must
      be introduced through [Parameters]. Reusing the same constant expression
      reuses its bind parameter. Separate calls do not share parameters, even
      when their values are equal; compilation never compares or encodes values
      to decide sharing. *)
  val constant : 'a Db_type.t -> 'a -> ('a, 'requirements) t

  (** Use [default] when the nullable expression evaluates to SQL [NULL].
      This includes a scalar subquery that returned no row. The result uses
      [default]'s database type and decoder; compilation checks compatible SQL
      types. SQL [COALESCE] does not distinguish
      an absent scalar row from a row containing [NULL]. *)
  val coalesce
    :  ('a option, 'requirements) t
    -> default:('a, 'requirements) t
    -> ('a, 'requirements) t

  (** Test a nullable expression with SQL [IS NULL]. *)
  val is_null : ('a option, 'requirements) t -> 'requirements Condition.t

  (** Test a nullable expression with SQL [IS NOT NULL]. *)
  val is_not_null : ('a option, 'requirements) t -> 'requirements Condition.t

  (** Test whether an expression equals one of the OCaml constants captured in
      the current AST. The constants are encoded as bind values. An empty list
      is normalized to SQL [FALSE]. *)
  val in_ : ('a, 'requirements) t -> 'a list -> 'requirements Condition.t

  (** Test whether an expression differs from every OCaml constant captured in
      the current AST. The constants are encoded as bind values. An empty list
      is normalized to SQL [TRUE]. As in SQL, a [NULL] in a non-empty list can
      make the predicate unknown. *)
  val not_in : ('a, 'requirements) t -> 'a list -> 'requirements Condition.t

  (** Test membership against typed SQL expressions instead of OCaml values. *)
  val in_exprs
    :  ('a, 'requirements) t
    -> ('a, 'requirements) t list
    -> 'requirements Condition.t

  (** Test non-membership against typed SQL expressions. *)
  val not_in_exprs
    :  ('a, 'requirements) t
    -> ('a, 'requirements) t list
    -> 'requirements Condition.t

  (** Test whether an expression lies inside an inclusive range whose OCaml
      bounds are captured in the current AST and encoded as bind values. *)
  val between : ('a, 'requirements) t -> lower:'a -> upper:'a -> 'requirements Condition.t

  (** Test an inclusive range using SQL expressions as both bounds. *)
  val between_exprs
    :  ('a, 'requirements) t
    -> lower:('a, 'requirements) t
    -> upper:('a, 'requirements) t
    -> 'requirements Condition.t

  (** Compare values with null-safe SQL semantics. PostgreSQL uses [IS DISTINCT
      FROM], while SQLite uses its equivalent [IS NOT] operator. *)
  val is_distinct_from
    :  ('a, 'requirements) t
    -> ('a, 'requirements) t
    -> 'requirements Condition.t

  (** Null-safe comparison with an OCaml constant captured in the current AST. *)
  val is_distinct_from_value : ('a, 'requirements) t -> 'a -> 'requirements Condition.t

  (** Build a searched SQL [CASE]. Conditions are tested in list order. An
      empty branch list yields [else_] directly at execution. All branch
      expressions have the same OCaml type; the compiler checks that their SQL
      types match and reports [Compile_error.Mismatched_sql_type] otherwise. *)
  val case
    :  ('requirements Condition.t * ('a, 'requirements) t) list
    -> else_:('a, 'requirements) t
    -> ('a, 'requirements) t

  (** Convert text to lowercase using the database's native function. The compiler
      checks that the SQL descriptor is text (including PostgreSQL varchar/bpchar);
      an OCaml [string] represented by another SQL type is rejected. Unicode
      handling depends on the database locale and extensions; built-in SQLite
      only converts ASCII letters. *)
  val lower : (string, 'requirements) t -> (string, 'requirements) t

  (** Convert text to uppercase with the same database-dependent character
      handling as [lower]. *)
  val upper : (string, 'requirements) t -> (string, 'requirements) t

  (** Return the number of characters in text. Lowering uses [CHAR_LENGTH] on
      PostgreSQL and [LENGTH] on SQLite. *)
  val length : (string, 'requirements) t -> (int, 'requirements) t

  (** Concatenate two text expressions with SQL [||]. *)
  val concat
    :  (string, 'requirements) t
    -> (string, 'requirements) t
    -> (string, 'requirements) t

  (** Concatenate text with an OCaml string captured in the current AST. *)
  val concat_value : (string, 'requirements) t -> string -> (string, 'requirements) t

  (** Count rows in the current aggregate group. *)
  val count_all : (int64, 'requirements) t

  (** Count non-null values of an expression. *)
  val count : ('a, 'requirements) t -> (int64, 'requirements) t

  (** Count distinct non-null values of an expression. *)
  val count_distinct : ('a, 'requirements) t -> (int64, 'requirements) t

  (** Average non-null values; empty or entirely null inputs yield [None]. Integer input is cast to floating point before aggregation. *)
  val avg_int : (int, 'r) t -> (float option, 'r) t

  (** Average non-null values; empty or entirely null inputs yield [None]. Integer input is cast to floating point before aggregation. *)
  val avg_int_nullable : (int option, 'r) t -> (float option, 'r) t

  (** Average non-null values; empty or entirely null inputs yield [None]. Integer input is cast to floating point before aggregation. *)
  val avg_int64 : (int64, 'r) t -> (float option, 'r) t

  (** Average non-null values; empty or entirely null inputs yield [None]. Integer input is cast to floating point before aggregation. *)
  val avg_int64_nullable : (int64 option, 'r) t -> (float option, 'r) t

  (** Average non-null values; empty or entirely null inputs yield [None]. *)
  val avg_float : (float, 'r) t -> (float option, 'r) t

  (** Average non-null values; empty or entirely null inputs yield [None]. *)
  val avg_float_nullable : (float option, 'r) t -> (float option, 'r) t

  (** SQL numeric CAST with provider-defined rounding, overflow and precision. *)
  val cast_int_to_int64 : (int, 'r) t -> (int64, 'r) t

  (** SQL numeric CAST with provider-defined rounding, overflow and precision. Preserves SQL [NULL]. *)
  val cast_int_to_int64_nullable : (int option, 'r) t -> (int64 option, 'r) t

  (** SQL numeric CAST with provider-defined rounding, overflow and precision. *)
  val cast_int_to_float : (int, 'r) t -> (float, 'r) t

  (** SQL numeric CAST with provider-defined rounding, overflow and precision. Preserves SQL [NULL]. *)
  val cast_int_to_float_nullable : (int option, 'r) t -> (float option, 'r) t

  (** SQL numeric CAST with provider-defined rounding, overflow and precision. *)
  val cast_int64_to_int : (int64, 'r) t -> (int, 'r) t

  (** SQL numeric CAST with provider-defined rounding, overflow and precision. Preserves SQL [NULL]. *)
  val cast_int64_to_int_nullable : (int64 option, 'r) t -> (int option, 'r) t

  (** SQL numeric CAST with provider-defined rounding, overflow and precision. *)
  val cast_int64_to_float : (int64, 'r) t -> (float, 'r) t

  (** SQL numeric CAST with provider-defined rounding, overflow and precision. Preserves SQL [NULL]. *)
  val cast_int64_to_float_nullable : (int64 option, 'r) t -> (float option, 'r) t

  (** SQL numeric CAST with provider-defined rounding, overflow and precision. *)
  val cast_float_to_int : (float, 'r) t -> (int, 'r) t

  (** SQL numeric CAST with provider-defined rounding, overflow and precision. Preserves SQL [NULL]. *)
  val cast_float_to_int_nullable : (float option, 'r) t -> (int option, 'r) t

  (** SQL numeric CAST with provider-defined rounding, overflow and precision. *)
  val cast_float_to_int64 : (float, 'r) t -> (int64, 'r) t

  (** SQL numeric CAST with provider-defined rounding, overflow and precision. Preserves SQL [NULL]. *)
  val cast_float_to_int64_nullable : (float option, 'r) t -> (int64 option, 'r) t

  (** Sum non-null [int] values into [int64]. SQL input must be integer or
      PostgreSQL smallint; mapped OCaml codecs do not change this requirement.
      An empty group, or one containing only nulls, returns [None]. *)
  val sum_int : (int, 'r) t -> (int64 option, 'r) t

  (** As [sum_int], accepting nullable input. *)
  val sum_int_nullable : (int option, 'r) t -> (int64 option, 'r) t

  (** Sum non-null [float] values. Empty or entirely null groups return [None]. *)
  val sum_float : (float, 'r) t -> (float option, 'r) t

  (** As [sum_float], accepting nullable input. *)
  val sum_float_nullable : (float option, 'r) t -> (float option, 'r) t

  (** Minimum non-null value of an ordered scalar type. An empty group returns
      [None]. The witness determines which types this operation supports. *)
  val min : 'a Db_type.Orderable.t -> ('a, 'r) t -> ('a option, 'r) t

  (** Maximum non-null value, with the same empty-group behavior as [min]. *)
  val max : 'a Db_type.Orderable.t -> ('a, 'r) t -> ('a option, 'r) t

  (** As [min], accepting nullable input without nesting options. *)
  val min_nullable : 'a Db_type.Orderable.t -> ('a option, 'r) t -> ('a option, 'r) t

  (** As [max], accepting nullable input without nesting options. *)
  val max_nullable : 'a Db_type.Orderable.t -> ('a option, 'r) t -> ('a option, 'r) t

  (** Embed a one-column SELECT, returning [None] when it returns no row.
      Compilation requires [LIMIT 0/1] or an aggregate belonging to this SELECT
      without [GROUP BY]. No limit is added implicitly. For an already nullable
      expression use [scalar_subquery_nullable]; compilation rejects nested
      option representations. *)
  val scalar_subquery : ('a, 'requirements) Scalar_query.t -> ('a option, 'requirements) t

  (** Embed a nullable one-column SELECT without adding another option layer.
      An absent row and a row containing SQL [NULL] both decode as [None].
      The cardinality requirements are the same as [scalar_subquery]. *)
  val scalar_subquery_nullable
    :  ('a option, 'requirements) Scalar_query.t
    -> ('a option, 'requirements) t

  (** The database's native [CURRENT_TIMESTAMP]. PostgreSQL uses the transaction
      start time; SQLite uses the current statement time with second precision. *)
  val current_timestamp : (Ptime.t, 'requirements) t

  (** Type-safe arithmetic over SQL integers represented as OCaml [int].
      Overflow behavior follows the database; SQLite may compute values wider
      than signed 32-bit, which adapters reject when decoded as [Db_type.int].
      Intermediate results used in conditions are not checked by decoding.
      The compiler requires matching numeric SQL descriptors; mapped codecs
      do not bypass this check. *)
  module Int : sig
    (** SQL arithmetic operators with the overflow and descriptor rules of
        the enclosing numeric module. *)
    module Infix : sig
      (** Add two SQL expressions; database arithmetic and overflow rules apply. *)
      val ( +. ) : (int, 'r) t -> (int, 'r) t -> (int, 'r) t

      (** Subtract the right SQL expression from the left. *)
      val ( -. ) : (int, 'r) t -> (int, 'r) t -> (int, 'r) t

      (** Multiply two SQL expressions; database arithmetic and overflow rules apply. *)
      val ( *. ) : (int, 'r) t -> (int, 'r) t -> (int, 'r) t

      (** Division returns [None] for a zero divisor in both dialects. *)
      val ( /. ) : (int, 'r) t -> (int, 'r) t -> (int option, 'r) t
    end
  end

  (** Type-safe arithmetic over SQL integers represented as OCaml [int64].
      PostgreSQL rejects overflow; SQLite can promote intermediate results to
      inexact [REAL]. Result decoding does not protect subsequent calculations
      or comparisons from that loss of precision. *)
  module Int64 : sig
    (** SQL arithmetic operators with the overflow and descriptor rules of
        the enclosing numeric module. *)
    module Infix : sig
      (** Add two SQL expressions; database arithmetic and overflow rules apply. *)
      val ( +. ) : (int64, 'r) t -> (int64, 'r) t -> (int64, 'r) t

      (** Subtract the right SQL expression from the left. *)
      val ( -. ) : (int64, 'r) t -> (int64, 'r) t -> (int64, 'r) t

      (** Multiply two SQL expressions; database arithmetic and overflow rules apply. *)
      val ( *. ) : (int64, 'r) t -> (int64, 'r) t -> (int64, 'r) t

      (** Division returns [None] for a zero divisor in both dialects. *)
      val ( /. ) : (int64, 'r) t -> (int64, 'r) t -> (int64 option, 'r) t
    end
  end

  (** Type-safe arithmetic over SQL floating-point values. *)
  module Float : sig
    (** SQL arithmetic operators with the overflow and descriptor rules of
        the enclosing numeric module. *)
    module Infix : sig
      (** Add two SQL expressions; database arithmetic and overflow rules apply. *)
      val ( +. ) : (float, 'r) t -> (float, 'r) t -> (float, 'r) t

      (** Subtract the right SQL expression from the left. *)
      val ( -. ) : (float, 'r) t -> (float, 'r) t -> (float, 'r) t

      (** Multiply two SQL expressions; database arithmetic and overflow rules apply. *)
      val ( *. ) : (float, 'r) t -> (float, 'r) t -> (float, 'r) t

      (** Division returns [None] for a zero divisor in both dialects. *)
      val ( /. ) : (float, 'r) t -> (float, 'r) t -> (float option, 'r) t
    end
  end

  (** Operators are the primary API for constructing comparisons. Operators with
      a dot compare expressions; operators ending with [$] capture a
      current-AST OCaml constant using the type carried by the left expression.
      Constants are encoded as SQL bind values. *)
  module Infix : sig
    (** SQL equality between two expressions. *)
    val ( =. ) : ('a, 'r) t -> ('a, 'r) t -> 'r Condition.t

    (** SQL inequality between two expressions. *)
    val ( <>. ) : ('a, 'r) t -> ('a, 'r) t -> 'r Condition.t

    (** SQL less-than comparison between two expressions. *)
    val ( <. ) : ('a, 'r) t -> ('a, 'r) t -> 'r Condition.t

    (** SQL less-than-or-equal comparison between two expressions. *)
    val ( <=. ) : ('a, 'r) t -> ('a, 'r) t -> 'r Condition.t

    (** SQL greater-than comparison between two expressions. *)
    val ( >. ) : ('a, 'r) t -> ('a, 'r) t -> 'r Condition.t

    (** SQL greater-than-or-equal comparison between two expressions. *)
    val ( >=. ) : ('a, 'r) t -> ('a, 'r) t -> 'r Condition.t

    (** SQL equality with an OCaml constant captured in the current AST. *)
    val ( =$ ) : ('a, 'r) t -> 'a -> 'r Condition.t

    (** SQL inequality with an OCaml constant captured in the current AST. *)
    val ( <>$ ) : ('a, 'r) t -> 'a -> 'r Condition.t

    (** SQL less-than comparison with an OCaml constant captured in the current AST. *)
    val ( <$ ) : ('a, 'r) t -> 'a -> 'r Condition.t

    (** SQL less-than-or-equal comparison with a current-AST OCaml constant. *)
    val ( <=$ ) : ('a, 'r) t -> 'a -> 'r Condition.t

    (** SQL greater-than comparison with an OCaml constant captured in the current AST. *)
    val ( >$ ) : ('a, 'r) t -> 'a -> 'r Condition.t

    (** SQL greater-than-or-equal comparison with a current-AST OCaml constant. *)
    val ( >=$ ) : ('a, 'r) t -> 'a -> 'r Condition.t

    (** Native SQL [LIKE] between text expressions. Case sensitivity and collation
        follow the database configuration. Built-in SQLite normally ignores
        ASCII case; PostgreSQL [LIKE] normally distinguishes it. *)
    val ( =~. ) : (string, 'r) t -> (string, 'r) t -> 'r Condition.t

    (** SQL [LIKE] with an OCaml pattern captured in the current AST. Wildcards
        are interpreted by the database and are not escaped by typed-sql. *)
    val ( =~$ ) : (string, 'r) t -> string -> 'r Condition.t
  end
end

(** A nullable runtime bind slot with a base-typed view for a guarded predicate.
    Both views refer to the same SQL parameter. *)
module Optional_parameter : sig
  (** Two typed views of one nullable bind slot. The non-null view is
      exposed only inside a guard built by [Query.where_optional_param]. *)
  type ('value, +'requirements) t

  (** Refer to the nullable bind value outside [Query.where_optional_param]. *)
  val nullable_expr : ('value, 'requirements) t -> ('value option, 'requirements) Expr.t
end

(** All expression-comparison and condition-composition operators. Opening this
    module is the recommended way to use operators while building queries. *)
module Infix : sig
  (** Comparison operators inherited from [Expr.Infix]. *)
  include module type of Expr.Infix

  (** Boolean operators inherited from [Condition.Infix]. *)
  include module type of Condition.Infix
end

(** Ordering keys local to a collection aggregate. *)
module Aggregate_order : sig
  (** One typed aggregate-local ordering key. *)
  type +'requirements t

  (** Sort collection elements by an expression in ascending order. *)
  val asc : ('a, 'requirements) Expr.t -> 'requirements t

  (** Sort collection elements by an expression in descending order. *)
  val desc : ('a, 'requirements) Expr.t -> 'requirements t
end

(** Applicative result projections. *)
module Projection : sig
  (** An applicative description of SELECT expressions and their result
      decoder. A standalone [return] projection is rejected because SQL SELECT must
      contain at least one expression. *)
  type ('a, +'requirements) t

  (** Standard applicative operations. [return] contributes no SQL expression;
      [map] changes only decoding; [both], [map2], [map3], [apply], and [all]
      concatenate selected expressions from left to right. *)
  include Base.Applicative.S2 with type ('a, 'requirements) t := ('a, 'requirements) t

  (** Add one typed SQL expression and decode its field unchanged. *)
  val expr : ('a, 'requirements) Expr.t -> ('a, 'requirements) t

  (** Select two expressions from left to right and decode them as a pair. *)
  val pair
    :  ('a, 'requirements) Expr.t
    -> ('b, 'requirements) Expr.t
    -> ('a * 'b, 'requirements) t

  (** Aggregate the projected fields over the current SQL group and decode
      them as a list. [order_by] is aggregate-local and therefore determines
      list order; without it the order is unspecified. [filter] excludes rows
      before aggregation, which is useful for nullable sides of outer joins.

      Rows are represented internally as positional JSON arrays, but JSON is
      not part of the public result type. Empty groups decode as the empty
      list. Binary fields are rejected during compilation. *)
  val multiset_agg
    :  ?filter:'requirements Condition.t
    -> ?order_by:'requirements Aggregate_order.t list
    -> ('a, 'requirements) t
    -> ('a list, 'requirements) t

  (** Applicative syntax. Prefer [let%map.Projection] with [ppx_let]; use
      [let+] and [and+] where the PPX is unavailable. *)
  module Let_syntax : sig
    (** Return a decoded constant without adding a SQL output field. *)
    val return : 'a -> ('a, 'requirements) t

    (** Applicative infix operators with the same left-to-right field order
        as [Projection]. *)
    include
      Base.Applicative.Applicative_infix2
      with type ('a, 'requirements) t := ('a, 'requirements) t

    (** Mapping syntax that changes only the decoded OCaml result. *)
    val ( let+ ) : ('a, 'requirements) t -> ('a -> 'b) -> ('b, 'requirements) t

    (** Combine projections in left-to-right SQL field order. *)
    val ( and+ )
      :  ('a, 'requirements) t
      -> ('b, 'requirements) t
      -> ('a * 'b, 'requirements) t

    (** Operations used by [ppx_let] for applicative composition. *)
    module Let_syntax : sig
      (** Return a decoded constant without adding a SQL output field. *)
      val return : 'a -> ('a, 'requirements) t

      (** Transform the decoded value without changing selected SQL fields. *)
      val map : ('a, 'requirements) t -> f:('a -> 'b) -> ('b, 'requirements) t

      (** Concatenate SQL fields from left to right and decode a pair. *)
      val both
        :  ('a, 'requirements) t
        -> ('b, 'requirements) t
        -> ('a * 'b, 'requirements) t

      (** Mapping syntax that changes only the decoded OCaml result. *)
      val ( let+ ) : ('a, 'requirements) t -> ('a -> 'b) -> ('b, 'requirements) t

      (** Combine projections in left-to-right SQL field order. *)
      val ( and+ )
        :  ('a, 'requirements) t
        -> ('b, 'requirements) t
        -> ('a * 'b, 'requirements) t

      (** Empty namespace required by the [ppx_let] expansion protocol. *)
      module Open_on_rhs : sig end
    end
  end
end

(** A nonempty aggregate projection. Its constructors add an aggregate SQL
    expression; the compiler separately checks that referenced sources belong
    to the query and that the aggregate is local. *)
module Aggregate_projection : sig
  (** A result decoder that contains at least one aggregate expression;
      SQL grouping and source scope are checked by the compiler. *)
  type ('a, +'requirements) t

  (** Change only the decoded OCaml result; retain the SQL aggregates. *)
  val map : ('a, 'r) t -> f:('a -> 'b) -> ('b, 'r) t

  (** Combine aggregate expressions from left to right. *)
  val both : ('a, 'r) t -> ('b, 'r) t -> ('a * 'b, 'r) t

  (** Syntax for combining aggregates. Prefer [let%map.Aggregate_projection]
      with [ppx_let]; use [let+] and [and+] where the PPX is unavailable.
      There is no [return]: a value without an aggregate would break the
      guarantee that this projection contains an aggregate. *)
  module Let_syntax : sig
    (** Mapping syntax that changes only the decoded OCaml result. *)
    val ( let+ ) : ('a, 'r) t -> ('a -> 'b) -> ('b, 'r) t

    (** Combine projections in left-to-right SQL field order. *)
    val ( and+ ) : ('a, 'r) t -> ('b, 'r) t -> ('a * 'b, 'r) t

    (** Operations used by [ppx_let] for applicative composition. *)
    module Let_syntax : sig
      (** The operations used by [ppx_let]; they have the semantics of [map]
          and [both] above. *)
      val map : ('a, 'r) t -> f:('a -> 'b) -> ('b, 'r) t

      (** Concatenate SQL fields from left to right and decode a pair. *)
      val both : ('a, 'r) t -> ('b, 'r) t -> ('a * 'b, 'r) t

      (** Mapping syntax that changes only the decoded OCaml result. *)
      val ( let+ ) : ('a, 'r) t -> ('a -> 'b) -> ('b, 'r) t

      (** Combine projections in left-to-right SQL field order. *)
      val ( and+ ) : ('a, 'r) t -> ('b, 'r) t -> ('a * 'b, 'r) t

      (** Empty namespace required by the [ppx_let] expansion protocol. *)
      module Open_on_rhs : sig end
    end
  end

  (** Count all rows, including rows with null fields. *)
  val count_all : (int64, 'r) t

  (** Count non-null values of an expression. *)
  val count : ('a, 'r) Expr.t -> (int64, 'r) t

  (** Count distinct non-null values of an expression. *)
  val count_distinct : ('a, 'r) Expr.t -> (int64, 'r) t

  (** Average non-null values; empty or entirely null inputs yield [None]. Integer input is cast to floating point before aggregation. *)
  val avg_int : (int, 'r) Expr.t -> (float option, 'r) t

  (** Average non-null values; empty or entirely null inputs yield [None]. Integer input is cast to floating point before aggregation. *)
  val avg_int_nullable : (int option, 'r) Expr.t -> (float option, 'r) t

  (** Average non-null values; empty or entirely null inputs yield [None]. Integer input is cast to floating point before aggregation. *)
  val avg_int64 : (int64, 'r) Expr.t -> (float option, 'r) t

  (** Average non-null values; empty or entirely null inputs yield [None]. Integer input is cast to floating point before aggregation. *)
  val avg_int64_nullable : (int64 option, 'r) Expr.t -> (float option, 'r) t

  (** Average non-null values; empty or entirely null inputs yield [None]. *)
  val avg_float : (float, 'r) Expr.t -> (float option, 'r) t

  (** Average non-null values; empty or entirely null inputs yield [None]. *)
  val avg_float_nullable : (float option, 'r) Expr.t -> (float option, 'r) t

  (** Sum [int] values into [int64]; empty or entirely null groups yield [None]. *)
  val sum_int : (int, 'r) Expr.t -> (int64 option, 'r) t

  (** As [sum_int], accepting nullable input. *)
  val sum_int_nullable : (int option, 'r) Expr.t -> (int64 option, 'r) t

  (** Sum [float] values; empty or entirely null groups yield [None]. *)
  val sum_float : (float, 'r) Expr.t -> (float option, 'r) t

  (** As [sum_float], accepting nullable input. *)
  val sum_float_nullable : (float option, 'r) Expr.t -> (float option, 'r) t

  (** Minimum of an ordered scalar type; an empty group yields [None]. *)
  val min : 'a Db_type.Orderable.t -> ('a, 'r) Expr.t -> ('a option, 'r) t

  (** Maximum of an ordered scalar type; an empty group yields [None]. *)
  val max : 'a Db_type.Orderable.t -> ('a, 'r) Expr.t -> ('a option, 'r) t

  (** As [min], accepting nullable input without nesting options. *)
  val min_nullable : 'a Db_type.Orderable.t -> ('a option, 'r) Expr.t -> ('a option, 'r) t

  (** As [max], accepting nullable input without nesting options. *)
  val max_nullable : 'a Db_type.Orderable.t -> ('a option, 'r) Expr.t -> ('a option, 'r) t

  (** Collect projected rows from the current group. [filter] excludes rows;
      [order_by] determines list order. Without ordering, list order is
      unspecified. Empty groups decode as empty lists. Unsupported field types
      are rejected during compilation. *)
  val multiset_agg
    :  ?filter:'r Condition.t
    -> ?order_by:'r Aggregate_order.t list
    -> ('a, 'r) Projection.t
    -> ('a list, 'r) t
end

(** Phantom proofs about SELECT result cardinality. These types describe what
    the DSL and compiler can prove before execution; adapters still enforce
    the requested runtime cardinality as a defensive check. *)
module Cardinality : sig
  (** No useful upper bound is known. This does not mean that the SELECT must
      return multiple rows. *)
  type many = [ `Many (** No upper row bound is imposed. *) ]

  (** The SELECT can return zero or one row. [Query.limit_one] establishes this
      proof. *)
  type at_most_one =
    [ `At_most_one (** The SELECT is proven to return at most one row. *) ]

  (** The SELECT is guaranteed to return one row. An [exactly_one] result is
      also accepted by APIs requiring [at_most_one]. *)
  type exactly_one =
    [ `At_most_one (** The SELECT is proven to return at most one row. *)
    | `Exactly_one (** The SELECT is proven to return exactly one row. *)
    ]
end

(** Finished statements that decode returned rows. *)
module Result_query : sig
  (** Marker for a completed SELECT. *)
  type select

  (** Marker for a completed INSERT, UPDATE, DELETE, or MERGE with [RETURNING]. *)
  type returning

  (** A deferred statement that returns decoded rows. ['cardinality] records a
      proof about the number of rows it can return; ['kind] distinguishes a
      SELECT from DML [RETURNING]. *)
  type ('result, 'kind, +'cardinality, +'requirements) t
end

(** Finished statements that return only an affected-row result. *)
module Command : sig
  (** A deferred INSERT, UPDATE, DELETE, or MERGE statement without returned rows. *)
  type +'requirements t
end

(** Typed raw PostgreSQL statements. SQL text is a trusted boundary; values
    must enter through [bind], never through string interpolation. *)
module Raw_sql : sig
  (** Positional result decoders for trusted raw SQL. Field declarations
      describe the actual SQL output; no SQL type inference is performed. *)
  module Output : sig
    (** An applicative output layout and decoder. Its field order must match
        the raw SQL result order exactly. *)
    type ('a, +'requirements) t

    (** One positional output field. Names describe SQL output and do not
        introduce table sources or SQL expressions into the caller's scope. *)
    val field : name:Identifier.t -> 'a Db_type.t -> ('a, 'requirements) t

    (** Applicative decoding operations. [return] adds no field, [map] changes
        only decoding, and composition concatenates fields from left to right. *)
    include Base.Applicative.S2 with type ('a, 'r) t := ('a, 'r) t

    (** Operations used by [ppx_let] for applicative composition. *)
    module Let_syntax : sig
      (** Return a decoded constant without adding a SQL output field. *)
      val return : 'a -> ('a, 'r) t

      (** Operations used by [ppx_let] for applicative composition. *)
      module Let_syntax : sig
        (** Return a decoded constant without adding a SQL output field. *)
        val return : 'a -> ('a, 'r) t

        (** Transform the decoded value without changing selected SQL fields. *)
        val map : ('a, 'r) t -> f:('a -> 'b) -> ('b, 'r) t

        (** Concatenate SQL fields from left to right and decode a pair. *)
        val both : ('a, 'r) t -> ('b, 'r) t -> ('a * 'b, 'r) t

        (** Empty namespace required by the [ppx_let] expansion protocol. *)
        module Open_on_rhs : sig end
      end
    end
  end

  (** Raw PostgreSQL syntax with typed bind holes. The caller owns syntax
      and output declarations; values passed through [bind] remain parameters. *)
  module Postgresql : sig
    (** One trusted SQL fragment or typed bind hole, retaining dialect requirements. *)
    type +'requirements part

    (** Trusted SQL syntax. Fragments must not introduce their own bind
        placeholders or statement terminators. SQL identifiers and literal syntax
        are the author's responsibility. The compiler does not parse or infer raw SQL types. *)
    val unsafe_sql : string -> 'r part

    (** Declare the expected SQL descriptor of a hole. Only parameter/constant
        expressions are accepted. Compilation checks SQL identity and nullable
        representation; binding checks slot ownership before database access. *)
    val bind : 'a Db_type.t -> ('a, 'r) Expr.t -> 'r part

    (** Declare SELECT output. [top_level_only] must be true for statements
        whose syntax cannot be nested, including data-modifying CTEs. *)
    val select
      :  ?top_level_only:bool
      -> output:('a, ([> `Not_sqlite ] as 'r)) Output.t
      -> 'r part list
      -> ('a, Result_query.select, Cardinality.many, 'r) Result_query.t

    (** Declare DML RETURNING output. This is not a SELECT relation. *)
    val returning
      :  output:('a, ([> `Not_sqlite ] as 'r)) Output.t
      -> 'r part list
      -> ('a, Result_query.returning, Cardinality.many, 'r) Result_query.t

    (** Declare INSERT/UPDATE/DELETE without RETURNING. The statement can also
        define an effect-only PostgreSQL CTE. *)
    val command : ([> `Not_sqlite ] as 'r) part list -> 'r Command.t
  end
end

(** A named, typed relation backed by a SELECT. The [table] and [columns]
    descriptors define the relation exposed to its enclosing query; the
    compiler verifies that they match the SELECT output. *)
module Derived_table : sig
  (** A SELECT paired with an explicit table descriptor for its exposed columns. *)
  type ('row, +'requirements) t

  (** A structural description of fields exposed by an inferred relation.
      Unlike [Projection.t], this type has no [map]: every field remains a SQL
      expression that can be referenced by an enclosing query. *)
  module Fields : sig
    (** A structural field layout with ordinary and null-extended accessor
        shapes. Composition preserves SQL field order and the OCaml pair structure. *)
    type ('fields, 'nullable_fields, 'requirements) t

    (** Expose one expression as a relation field. Its SQL name is assigned
        deterministically. *)
    val expr
      :  ('value, 'requirements) Expr.t
      -> ( ('value, 'requirements) Expr.t
           , ('value option, 'requirements) Expr.t
           , 'requirements )
           t

    (** Combine two structural field descriptions, preserving their shape. *)
    val both
      :  ('left, 'nullable_left, 'requirements) t
      -> ('right, 'nullable_right, 'requirements) t
      -> ('left * 'right, 'nullable_left * 'nullable_right, 'requirements) t

    (** Expose two expressions as a pair of relation fields. *)
    val pair
      :  ('left, 'requirements) Expr.t
      -> ('right, 'requirements) Expr.t
      -> ( ('left, 'requirements) Expr.t * ('right, 'requirements) Expr.t
           , ('left option, 'requirements) Expr.t * ('right option, 'requirements) Expr.t
           , 'requirements )
           t
  end

  (** A derived relation whose visible field accessors were inferred from the
      expressions passed to [Query.select_relation]. *)
  type ('fields, 'nullable_fields, 'requirements) inferred

  (** Give a SELECT result a relation descriptor so it can be used as a FROM
      source or JOIN target. [columns] must project direct columns from [table]
      in the relation's declared order. The inner result's cardinality proof
      is not exposed by the relation; a SELECT started from it has
      [Cardinality.many]. *)
  val create
    :  table:'row Table.t
    -> columns:('row Table_ref.t -> ('columns, 'requirements) Projection.t)
    -> ('result, Result_query.select, 'cardinality, 'requirements) Result_query.t
    -> ('row, 'requirements) t
end

(** Typed SQL [VALUES] rows used as a [FROM] or join source. The [Table.t] and
    column descriptors name the virtual relation; they do not cause a read from
    a database table. Literal cell values remain bind parameters. *)
module Values : sig
  (** A deferred nonempty VALUES relation with an explicit column descriptor. *)
  type ('row, +'requirements) t

  (** Structurally typed rows. Every row in [create] has the same field shape;
      the compiler also checks the ordered database types, including
      nullability and mapped codec identity, against the declared columns. *)
  module Row : sig
    (** The same structural field description used by inferred derived relations;
        nullable accessors account for outer-join null extension. *)
    type ('fields, 'nullable_fields, 'requirements) t =
      ('fields, 'nullable_fields, 'requirements) Derived_table.Fields.t

    (** Make a one-field row. *)
    val expr
      :  ('value, 'requirements) Expr.t
      -> ( ('value, 'requirements) Expr.t
           , ('value option, 'requirements) Expr.t
           , 'requirements )
           t

    (** Concatenate row shapes, preserving their nested OCaml pair. *)
    val both
      :  ('left, 'nullable_left, 'requirements) t
      -> ('right, 'nullable_right, 'requirements) t
      -> ('left * 'right, 'nullable_left * 'nullable_right, 'requirements) t

    (** Make a two-field row. *)
    val pair
      :  ('left, 'requirements) Expr.t
      -> ('right, 'requirements) Expr.t
      -> ( ('left, 'requirements) Expr.t * ('right, 'requirements) Expr.t
           , ('left option, 'requirements) Expr.t * ('right option, 'requirements) Expr.t
           , 'requirements )
           t
  end

  (** A dynamically shaped row cell. Its type is checked against the declared
      column descriptors during compilation. *)
  module Cell : sig
    (** An existentially packaged cell expression. Its position and SQL
        descriptor are checked against the declared VALUES columns at compilation. *)
    type +'requirements t

    (** Package one typed expression for a dynamic row; compilation checks its
        database type against the corresponding relation column. *)
    val expr : ('value, 'requirements) Expr.t -> 'requirements t
  end

  (** Create named columns and rows whose OCaml field structure is checked at
      construction sites. Rows must match the declared columns in width and
      database types when compiled. [columns] must describe distinct direct
      columns of [table]. The [first] argument ensures the relation has a row.
      Cell expressions may contain independent scalar subqueries; references
      to enclosing sources and aggregates are rejected. *)
  val create
    :  table:'row Table.t
    -> columns:('row Table_ref.t -> ('columns, 'requirements) Projection.t)
    -> first:('fields, 'nullable_fields, 'requirements) Row.t
    -> rest:('fields, 'nullable_fields, 'requirements) Row.t list
    -> ('row, 'requirements) t

  (** Create rows from dynamically shaped cell lists. The compiler checks that
      each row has the declared number and database types of fields. An empty
      row list is a compilation error. Cells may contain independent
      expressions and scalar subqueries; references to enclosing sources and
      aggregates are rejected. *)
  val create_dynamic
    :  table:'row Table.t
    -> columns:('row Table_ref.t -> ('columns, 'requirements) Projection.t)
    -> rows:'requirements Cell.t list list
    -> ('row, 'requirements) t
end

(** Common table expressions. A definition has a typed handle which is valid
    only in the callback passed to [with_result] or [with_command]. *)
module Cte : sig
  (** A relation made available by a CTE definition. *)
  type 'row t

  (** A CTE definition and the handle through which it can be referenced. *)
  type ('handle, +'requirements) definition

  (** A recursive CTE handle whose fields have the structure inferred from
      [Derived_table.Fields]. *)
  type ('fields, 'nullable_fields, +'requirements) inferred

  (** PostgreSQL and SQLite materialization hints for a non-recursive SELECT
      CTE. SQLite requires version 3.35 or later. *)
  type materialization =
    [ `Materialized (** Request a materialized CTE evaluation boundary. *)
    | `Not_materialized (** Permit the database to inline the CTE where supported. *)
    ]

  (** Choose duplicate-eliminating or duplicate-preserving recursion. *)
  type recursion =
    [ `Union (** Eliminate duplicate recursive rows using UNION. *)
    | `Union_all (** Preserve duplicate recursive rows using UNION ALL. *)
    ]

  (** Define a non-recursive CTE from a typed relation. A CTE handle describes
      its columns, not the number of rows produced by its definition. *)
  val select
    :  ?materialization:materialization
    -> ('row, 'requirements) Derived_table.t
    -> ('row t, 'requirements) definition

  (** Define one recursive CTE. [anchor] cannot reference the new CTE;
      [step] receives its sole typed self-reference. Compilation rejects local
      recursive-term aggregates, including [HAVING] and [ORDER BY], and a
      self-reference on the nullable side of a [LEFT JOIN]. *)
  val recursive
    :  union:recursion
    -> anchor:('row, 'requirements) Derived_table.t
    -> step:('row t -> ('row, 'requirements) Derived_table.t)
    -> ('row t, 'requirements) definition

  (** Define a recursive CTE from structurally described relations. [anchor]
      cannot reference the new CTE; [step] receives its sole typed
      self-reference. The anchor and step must have the same field structure;
      the compiler also checks their database types and applies the same
      recursive-term restrictions as [recursive]. *)
  val recursive_relation
    :  union:recursion
    -> anchor:('fields, 'nullable_fields, 'requirements) Derived_table.inferred
    -> step:
         (('fields, 'nullable_fields, 'requirements) inferred
          -> ('fields, 'nullable_fields, 'requirements) Derived_table.inferred)
    -> (('fields, 'nullable_fields, 'requirements) inferred, 'requirements) definition

  (** Attach a CTE to a SELECT or a DML statement with [RETURNING], including
      MERGE on PostgreSQL 17 or later. The callback receives the CTE handle in
      lexical scope. The result cardinality proof is preserved. An outer WITH
      for MERGE cannot be recursive; put recursion inside its derived source. *)
  val with_result
    :  ('handle, 'requirements) definition
    -> f:('handle -> ('result, 'kind, 'cardinality, 'requirements) Result_query.t)
    -> ('result, 'kind, 'cardinality, 'requirements) Result_query.t

  (** Attach a CTE to an INSERT, UPDATE, DELETE, or MERGE command. MERGE
      requires PostgreSQL 17 or later; its outer WITH cannot be recursive. *)
  val with_command
    :  ('handle, 'requirements) definition
    -> f:('handle -> 'requirements Command.t)
    -> 'requirements Command.t
end

(** Immutable SELECT builders. *)
module Query : sig
  (** Marker for a SELECT without [GROUP BY]. *)
  type ungrouped

  (** Marker for a SELECT with at least one [GROUP BY] expression. *)
  type grouped

  (** An immutable SELECT builder. ['ctx] is the callback context of visible
      table references; ['grouping] tracks whether [GROUP BY] is present;
      ['cardinality] is the current row-bound proof. *)
  type ('ctx, 'grouping, +'cardinality, +'requirements) t

  (** SELECT builder for one ungrouped aggregate row. It supports sources,
      joins, and filters, but has no grouping, [HAVING], or pagination. Finish
      it with [aggregate_one]; the compiler still checks source locality. *)
  module Aggregate : sig
    (** An unfinished ungrouped aggregate SELECT. The context tracks visible
        sources; finishing requires a nonempty aggregate projection. *)
    type ('ctx, +'requirements) t

    (** Start with a table. *)
    val from : 'row Table.t -> ('row Table_ref.t, 'r) t

    (** Start with a named derived table. *)
    val from_derived : ('row, 'r) Derived_table.t -> ('row Table_ref.t, 'r) t

    (** Start with an inferred derived relation. *)
    val from_relation
      :  ('fields, 'nullable_fields, 'r) Derived_table.inferred
      -> ('fields, 'r) t

    (** Start with a typed [VALUES] relation. *)
    val from_values : ('row, 'r) Values.t -> ('row Table_ref.t, 'r) t

    (** Start with a CTE visible in the current lexical scope. *)
    val from_cte : 'row Cte.t -> ('row Table_ref.t, 'r) t

    (** Append a cross join to a table. *)
    val cross_join : 'row Table.t -> ('ctx, 'r) t -> ('ctx * 'row Table_ref.t, 'r) t

    (** Add an inner join to a table; [on] sees both the old and new sources. *)
    val inner_join
      :  'row Table.t
      -> on:('ctx -> 'row Table_ref.t -> 'r Condition.t)
      -> ('ctx, 'r) t
      -> ('ctx * 'row Table_ref.t, 'r) t

    (** Add a left join; fields of the new source are nullable. *)
    val left_join
      :  'row Table.t
      -> on:('ctx -> 'row Table_ref.t -> 'r Condition.t)
      -> ('ctx, 'r) t
      -> ('ctx * 'row Nullable_table_ref.t, 'r) t

    (** Inner join a named derived table. *)
    val inner_join_derived
      :  ('row, 'r) Derived_table.t
      -> on:('ctx -> 'row Table_ref.t -> 'r Condition.t)
      -> ('ctx, 'r) t
      -> ('ctx * 'row Table_ref.t, 'r) t

    (** Left join a named derived table. *)
    val left_join_derived
      :  ('row, 'r) Derived_table.t
      -> on:('ctx -> 'row Table_ref.t -> 'r Condition.t)
      -> ('ctx, 'r) t
      -> ('ctx * 'row Nullable_table_ref.t, 'r) t

    (** Inner join an inferred relation. *)
    val inner_join_relation
      :  ('fields, 'nullable_fields, 'r) Derived_table.inferred
      -> on:('ctx -> 'fields -> 'r Condition.t)
      -> ('ctx, 'r) t
      -> ('ctx * 'fields, 'r) t

    (** Left join an inferred relation; its fields become nullable. *)
    val left_join_relation
      :  ('fields, 'nullable_fields, 'r) Derived_table.inferred
      -> on:('ctx -> 'fields -> 'r Condition.t)
      -> ('ctx, 'r) t
      -> ('ctx * 'nullable_fields, 'r) t

    (** Join a typed [VALUES] relation. *)
    val inner_join_values
      :  ('row, 'r) Values.t
      -> on:('ctx -> 'row Table_ref.t -> 'r Condition.t)
      -> ('ctx, 'r) t
      -> ('ctx * 'row Table_ref.t, 'r) t

    (** Left join a typed [VALUES] relation; its fields become nullable. *)
    val left_join_values
      :  ('row, 'r) Values.t
      -> on:('ctx -> 'row Table_ref.t -> 'r Condition.t)
      -> ('ctx, 'r) t
      -> ('ctx * 'row Nullable_table_ref.t, 'r) t

    (** Inner join a CTE in scope. *)
    val inner_join_cte
      :  'row Cte.t
      -> on:('ctx -> 'row Table_ref.t -> 'r Condition.t)
      -> ('ctx, 'r) t
      -> ('ctx * 'row Table_ref.t, 'r) t

    (** Left join a CTE in scope. *)
    val left_join_cte
      :  'row Cte.t
      -> on:('ctx -> 'row Table_ref.t -> 'r Condition.t)
      -> ('ctx, 'r) t
      -> ('ctx * 'row Nullable_table_ref.t, 'r) t

    (** Filter input rows before aggregation. *)
    val where : ('ctx -> 'r Condition.t) -> ('ctx, 'r) t -> ('ctx, 'r) t

    (** Add a filter only when the option has a value. *)
    val where_opt
      :  'a option
      -> f:('ctx -> 'a -> 'r Condition.t)
      -> ('ctx, 'r) t
      -> ('ctx, 'r) t

    (** Keep SQL shape stable for an optional bind parameter: absent values
        disable the predicate without rebuilding the statement. The predicate
        receives the base-typed view of the guarded bind slot. *)
    val where_optional_param
      :  ('a, 'r) Optional_parameter.t
      -> f:('ctx -> ('a, 'r) Expr.t -> 'r Condition.t)
      -> ('ctx, 'r) t
      -> ('ctx, 'r) t
  end

  (** Direction for one [ORDER BY] key. *)
  type direction =
    [ `Asc (** Ascending SQL order. *)
    | `Desc (** Descending SQL order. *)
    ]

  (** Start a SELECT builder from one table. Subsequent callbacks receive the
      only valid reference to this occurrence. A new source has cardinality
      [Cardinality.many]. *)
  val from
    :  'row Table.t
    -> ('row Table_ref.t, ungrouped, Cardinality.many, 'requirements) t

  (** Start a SELECT builder from a typed derived relation. The new outer
      SELECT starts with [Cardinality.many] independently of the inner query. *)
  val from_derived
    :  ('row, 'requirements) Derived_table.t
    -> ('row Table_ref.t, ungrouped, Cardinality.many, 'requirements) t

  (** Start a SELECT from a relation built by [select_relation]. The context
      has the same structural shape as its [Derived_table.Fields] value. The
      new outer SELECT starts with [Cardinality.many]. *)
  val from_relation
    :  ('fields, 'nullable_fields, 'requirements) Derived_table.inferred
    -> ('fields, ungrouped, Cardinality.many, 'requirements) t

  (** Start a SELECT from a typed [VALUES] relation. *)
  val from_values
    :  ('row, 'requirements) Values.t
    -> ('row Table_ref.t, ungrouped, Cardinality.many, 'requirements) t

  (** Start a SELECT builder from a CTE handle in lexical scope. The new outer
      SELECT starts with [Cardinality.many]. *)
  val from_cte
    :  'row Cte.t
    -> ('row Table_ref.t, ungrouped, Cardinality.many, 'requirements) t

  (** Start a SELECT from a structural recursive CTE handle. The context has
      the same shape as the CTE's anchor fields. *)
  val from_cte_relation
    :  ('fields, 'nullable_fields, 'requirements) Cte.inferred
    -> ('fields, ungrouped, Cardinality.many, 'requirements) t

  (** Finish the builder with a result projection. Keeping [select] last avoids
      a temporary projection while filters and joins are assembled. The
      builder's cardinality proof is preserved in the [Result_query]. *)
  val select
    :  ('ctx -> ('result, 'requirements) Projection.t)
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t
    -> ('result, Result_query.select, 'cardinality, 'requirements) Result_query.t

  (** Collect every row of a finished SELECT into one projected list. The
      nested SELECT may be correlated with sources visible where this value is
      constructed, and retains its filters, grouping, set operations,
      ordering and pagination. Empty results decode as the empty list.

      As with SQL multisets, element order is not a semantic guarantee even
      when the nested query has [ORDER BY]. Use [Projection.multiset_agg] with
      aggregate-local [order_by] when list order is part of the contract. *)
  val multiset
    :  ('result, Result_query.select, 'cardinality, 'requirements) Result_query.t
    -> ('result list, 'requirements) Projection.t

  (** Finish an ungrouped aggregate SELECT and establish cardinality
      [Cardinality.exactly_one]. The compiler requires at least one local
      aggregate and rejects [HAVING],
      [OFFSET], a parameterized row limit, and a literal row limit below one.
      Use regular [select] when the query does not satisfy this contract. *)
  val select_exactly_one
    :  ('ctx -> ('result, 'requirements) Projection.t)
    -> ('ctx, ungrouped, 'cardinality, 'requirements) t
    -> ( 'result
         , Result_query.select
         , Cardinality.exactly_one
         , 'requirements )
         Result_query.t

  (** Select one scalar expression without [FROM]. PostgreSQL and SQLite
      produce exactly one row; the compiler checks any references captured by
      the expression and rejects unavailable sources. A nullable expression
      may still decode as [None]. *)
  val select_one
    :  ('a, 'requirements) Expr.t
    -> ('a, Result_query.select, Cardinality.exactly_one, 'requirements) Result_query.t

  (** Make a structural one-field relation from an expression selected without
      [FROM]. This is useful as an anchor that does not depend on table rows. *)
  val select_one_relation
    :  ('a, 'requirements) Expr.t
    -> ( ('a, 'requirements) Expr.t
         , ('a option, 'requirements) Expr.t
         , 'requirements )
         Derived_table.inferred

  (** Finish an ungrouped aggregate builder with an [exactly_one] result type.
      [Aggregate_projection] ensures an aggregate expression is present; the
      compiler verifies source locality and rejects invalid SQL. *)
  val aggregate_one
    :  ('ctx -> ('result, 'requirements) Aggregate_projection.t)
    -> ('ctx, 'requirements) Aggregate.t
    -> ( 'result
         , Result_query.select
         , Cardinality.exactly_one
         , 'requirements )
         Result_query.t

  (** Finish the builder as a reusable derived relation. Only structural
      [Derived_table.Fields] values are accepted, so arbitrary decoding through
      [Projection.map] cannot be exposed as SQL fields. The builder's
      cardinality proof is intentionally absent from the resulting relation;
      an outer SELECT starts with [Cardinality.many]. *)
  val select_relation
    :  ('ctx -> ('fields, 'nullable_fields, 'requirements) Derived_table.Fields.t)
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t
    -> ('fields, 'nullable_fields, 'requirements) Derived_table.inferred

  (** Finish a builder as a one-expression query suitable for a scalar
      subquery or [IN] predicate. When embedded with [Expr.scalar], the
      compiler checks the query's SQL shape for an at-most-one-row guarantee;
      that check is independent of the public cardinality phantom. *)
  val select_scalar
    :  ('ctx -> ('value, 'requirements) Expr.t)
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t
    -> ('value, 'requirements) Scalar_query.t

  (** Test whether an unfinished SELECT returns at least one row. Its
      projection is intentionally omitted and rendered as [SELECT 1]. The
      query may capture references from the enclosing callback. *)
  val exists
    :  ('inner_ctx, 'grouping, 'cardinality, 'requirements) t
    -> 'requirements Condition.t

  (** Test whether an unfinished SELECT returns at least one row and use the
      result as a non-null boolean expression in a projection. An empty result
      gives [false]. The SELECT projection is intentionally omitted and
      rendered as [SELECT 1]. The query may capture references from the
      enclosing callback; invalid source references fail compilation. *)
  val exists_expr
    :  ('inner_ctx, 'grouping, 'cardinality, 'requirements) t
    -> (bool, 'requirements) Expr.t

  (** Negated [EXISTS]. *)
  val not_exists
    :  ('inner_ctx, 'grouping, 'cardinality, 'requirements) t
    -> 'requirements Condition.t

  (** Test membership in a typed one-column SELECT. *)
  val in_subquery
    :  ('a, 'requirements) Expr.t
    -> ('a, 'requirements) Scalar_query.t
    -> 'requirements Condition.t

  (** Test non-membership in a typed one-column SELECT. *)
  val not_in_subquery
    :  ('a, 'requirements) Expr.t
    -> ('a, 'requirements) Scalar_query.t
    -> 'requirements Condition.t

  (** Append a [CROSS JOIN] to a table. The new source is a regular reference;
      the current cardinality bound is preserved. *)
  val cross_join
    :  'row Table.t
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t
    -> ('ctx * 'row Table_ref.t, 'grouping, 'cardinality, 'requirements) t

  (** Append an [INNER JOIN]. The [on] callback sees the existing context and a
      regular reference to the newly joined table. Any existing cardinality
      bound is preserved because [LIMIT] applies after joins. *)
  val inner_join
    :  'row Table.t
    -> on:('ctx -> 'row Table_ref.t -> 'requirements Condition.t)
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t
    -> ('ctx * 'row Table_ref.t, 'grouping, 'cardinality, 'requirements) t

  (** [on] sees the new table before null extension. Subsequent callbacks
      receive a nullable reference and must use [Expr.nullable_column]. Any
      existing cardinality bound is preserved. *)
  val left_join
    :  'row Table.t
    -> on:('ctx -> 'row Table_ref.t -> 'requirements Condition.t)
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t
    -> ('ctx * 'row Nullable_table_ref.t, 'grouping, 'cardinality, 'requirements) t

  (** Join a typed derived relation while preserving the current cardinality
      bound. *)
  val inner_join_derived
    :  ('row, 'requirements) Derived_table.t
    -> on:('ctx -> 'row Table_ref.t -> 'requirements Condition.t)
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t
    -> ('ctx * 'row Table_ref.t, 'grouping, 'cardinality, 'requirements) t

  (** Left join a typed derived relation. The appended reference is nullable;
      the current cardinality bound is preserved. *)
  val left_join_derived
    :  ('row, 'requirements) Derived_table.t
    -> on:('ctx -> 'row Table_ref.t -> 'requirements Condition.t)
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t
    -> ('ctx * 'row Nullable_table_ref.t, 'grouping, 'cardinality, 'requirements) t

  (** Join a relation built by [select_relation]. The appended context has the
      structural shape declared by its fields. The current cardinality bound
      is preserved. *)
  val inner_join_relation
    :  ('fields, 'nullable_fields, 'requirements) Derived_table.inferred
    -> on:('ctx -> 'fields -> 'requirements Condition.t)
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t
    -> ('ctx * 'fields, 'grouping, 'cardinality, 'requirements) t

  (** Left join a relation built by [select_relation]. Its exposed expressions
      are nullable after the join. The current cardinality bound is preserved. *)
  val left_join_relation
    :  ('fields, 'nullable_fields, 'requirements) Derived_table.inferred
    -> on:('ctx -> 'fields -> 'requirements Condition.t)
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t
    -> ('ctx * 'nullable_fields, 'grouping, 'cardinality, 'requirements) t

  (** Join a typed [VALUES] relation while preserving the current cardinality
      bound. *)
  val inner_join_values
    :  ('row, 'requirements) Values.t
    -> on:('ctx -> 'row Table_ref.t -> 'requirements Condition.t)
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t
    -> ('ctx * 'row Table_ref.t, 'grouping, 'cardinality, 'requirements) t

  (** Left join a typed [VALUES] relation; the appended reference is nullable. *)
  val left_join_values
    :  ('row, 'requirements) Values.t
    -> on:('ctx -> 'row Table_ref.t -> 'requirements Condition.t)
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t
    -> ('ctx * 'row Nullable_table_ref.t, 'grouping, 'cardinality, 'requirements) t

  (** Join a CTE handle in lexical scope while preserving the current
      cardinality bound. *)
  val inner_join_cte
    :  'row Cte.t
    -> on:('ctx -> 'row Table_ref.t -> 'requirements Condition.t)
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t
    -> ('ctx * 'row Table_ref.t, 'grouping, 'cardinality, 'requirements) t

  (** Left join a CTE handle. The appended reference is nullable; the current
      cardinality bound is preserved. *)
  val left_join_cte
    :  'row Cte.t
    -> on:('ctx -> 'row Table_ref.t -> 'requirements Condition.t)
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t
    -> ('ctx * 'row Nullable_table_ref.t, 'grouping, 'cardinality, 'requirements) t

  (** Join a structural recursive CTE. The appended context has the same
      fields as its anchor. *)
  val inner_join_cte_relation
    :  ('fields, 'nullable_fields, 'requirements) Cte.inferred
    -> on:('ctx -> 'fields -> 'requirements Condition.t)
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t
    -> ('ctx * 'fields, 'grouping, 'cardinality, 'requirements) t

  (** Left join a structural recursive CTE; its fields are nullable. *)
  val left_join_cte_relation
    :  ('fields, 'nullable_fields, 'requirements) Cte.inferred
    -> on:('ctx -> 'fields -> 'requirements Condition.t)
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t
    -> ('ctx * 'nullable_fields, 'grouping, 'cardinality, 'requirements) t

  (** Repeated calls combine predicates with SQL AND. Filtering preserves any
      existing upper bound on result rows. Aggregates owned by this SELECT are
      rejected, including inside correlated subqueries. Local aggregates of a
      nested SELECT remain allowed. The same rule applies to JOIN predicates. *)
  val where
    :  ('ctx -> 'requirements Condition.t)
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t

  (** Add a predicate only when the optional value is [Some]. [None] returns
      the same immutable query unchanged. The cardinality bound is preserved. *)
  val where_opt
    :  'value option
    -> f:('ctx -> 'value -> 'requirements Condition.t)
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t

  (** Add a fixed-shape optional predicate controlled by a nullable bind slot.
      The rendered condition is [(parameter IS NULL OR predicate)]. This is
      useful for nullable runtime parameters in static statements: unlike
      [where_opt], it does not change the SQL shape. The predicate receives a
      base-typed view of the same slot; SQL still binds [None] as [NULL], so
      only the enclosing null guard disables the predicate. The cardinality
      bound is preserved. *)
  val where_optional_param
    :  ('value, 'requirements) Optional_parameter.t
    -> f:('ctx -> ('value, 'requirements) Expr.t -> 'requirements Condition.t)
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t

  (** Remove duplicate result rows with portable SQL [DISTINCT]. The
      cardinality bound is preserved. *)
  val distinct
    :  ('ctx, 'grouping, 'cardinality, 'requirements) t
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t

  (** Append one [GROUP BY] expression. Repeated calls preserve call order and
      any existing cardinality bound. Aggregates owned by this SELECT are
      rejected. Projection, [HAVING], and ordering may repeat the same grouped
      expression, including [CASE] conditions. Bind parameters in repeated
      expressions must share constant expressions or parameter slots; creating
      equal constants again does not establish grouping identity. *)
  val group_by
    :  ('ctx -> ('value, 'requirements) Expr.t)
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t
    -> ('ctx, grouped, 'cardinality, 'requirements) t

  (** Add an aggregate-group predicate. Repeated calls combine predicates with
      SQL [AND]. The compiler rejects ungrouped non-aggregate expressions. The
      current upper bound is preserved. *)
  val having
    :  ('ctx -> 'requirements Condition.t)
    -> ('ctx, grouped, 'cardinality, 'requirements) t
    -> ('ctx, grouped, 'cardinality, 'requirements) t

  (** Append one ordering key. Repeated calls preserve call order and the
      current cardinality bound. Nullable keys place [NULL] last with [Asc]
      and first with [Desc] on both supported dialects. *)
  val order_by
    :  ('ctx -> ('value, 'requirements) Expr.t)
    -> direction
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t

  (** Set the maximum number of returned rows. The row count is rendered as a
      bind parameter, and the compiler rejects negative values. A later call
      replaces the previous row limit. Because an arbitrary integer may exceed
      one, this operation resets the proof to [Cardinality.many], even when the
      supplied value happens to be zero or one. *)
  val limit
    :  int
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t
    -> ('ctx, 'grouping, Cardinality.many, 'requirements) t

  (** Set [LIMIT 1] as a bind parameter. This proves that the SELECT returns at
      most one row. A later [limit], [limit_param], or PostgreSQL
      [Postgresql.Query.fetch_with_ties] replaces that proof. It does not
      prove that a row exists, so the result is unsuitable for
      [Statement.with_parameters] with [parameters.query_one]. *)
  val limit_one
    :  ('ctx, 'grouping, 'cardinality, 'requirements) t
    -> ('ctx, 'grouping, Cardinality.at_most_one, 'requirements) t

  (** Set the number of rows to skip. The count is rendered as a bind
      parameter, and the compiler rejects negative values. A later call
      replaces the previous offset. Skipping rows preserves an existing upper
      bound. *)
  val offset
    :  int
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t

  (** Set [LIMIT] from a runtime statement parameter validated as non-negative
      before execution. Since the value is unknown while the statement is
      built, this resets the cardinality proof to [Cardinality.many]. *)
  val limit_param
    :  'requirements Pagination_parameter.t
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t
    -> ('ctx, 'grouping, Cardinality.many, 'requirements) t

  (** Set [OFFSET] from a runtime statement parameter validated as
      non-negative before execution. Skipping rows preserves an existing upper
      bound. *)
  val offset_param
    :  'requirements Pagination_parameter.t
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t
    -> ('ctx, 'grouping, 'cardinality, 'requirements) t

  (** Combine two SELECT results using portable SQL set operations. The
      compiler verifies that both projected database-type sequences match.
      Every set operation resets cardinality to [Cardinality.many], regardless
      of operand proofs. The combined result uses the left projection's
      decoder. The optional [order_by] orders by selected output fields using
      checked SQL identifiers, such as [Column.name Book.id_column]. Each field
      must occur exactly once in the left projection. *)
  val union
    :  ?order_by:(Identifier.t * direction) list
    -> ('result, Result_query.select, 'left_cardinality, 'requirements) Result_query.t
    -> ('result, Result_query.select, 'right_cardinality, 'requirements) Result_query.t
    -> ('result, Result_query.select, Cardinality.many, 'requirements) Result_query.t

  (** Combine results with duplicate-preserving [UNION ALL]. An optional
      [order_by] orders by selected output fields using checked SQL identifiers. *)
  val union_all
    :  ?order_by:(Identifier.t * direction) list
    -> ('result, Result_query.select, 'left_cardinality, 'requirements) Result_query.t
    -> ('result, Result_query.select, 'right_cardinality, 'requirements) Result_query.t
    -> ('result, Result_query.select, Cardinality.many, 'requirements) Result_query.t

  (** Return distinct rows present in both operands with [INTERSECT]. An
      optional [order_by] orders by selected output fields using checked SQL
      identifiers. *)
  val intersect
    :  ?order_by:(Identifier.t * direction) list
    -> ('result, Result_query.select, 'left_cardinality, 'requirements) Result_query.t
    -> ('result, Result_query.select, 'right_cardinality, 'requirements) Result_query.t
    -> ('result, Result_query.select, Cardinality.many, 'requirements) Result_query.t

  (** Return distinct left rows absent from the right operand with [EXCEPT]. An
      optional [order_by] orders by selected output fields using checked SQL
      identifiers. *)
  val except
    :  ?order_by:(Identifier.t * direction) list
    -> ('result, Result_query.select, 'left_cardinality, 'requirements) Result_query.t
    -> ('result, Result_query.select, 'right_cardinality, 'requirements) Result_query.t
    -> ('result, Result_query.select, Cardinality.many, 'requirements) Result_query.t
end

(** Typed assignments shared by INSERT, UPDATE, conflict updates, and MERGE.
    Assignments retain column ownership, but acquire target source identity only
    when attached to a builder. Values always remain bind parameters. *)
module Assignment : sig
  (** An assignment or omitted entry for one phantom table row type.
      Compilation checks actual descriptor ownership, SQL type and source scope. *)
  type ('row, +'requirements) t

  (** Assign a typed expression. Nullability is part of the column value
      type; SQL descriptor compatibility is checked during compilation. *)
  val expr : ('row, 'base, 'value) Column.t -> ('value, 'r) Expr.t -> ('row, 'r) t

  (** Infix form of [expr], with the same ownership and SQL-type checks. *)
  val ( := ) : ('row, 'base, 'value) Column.t -> ('value, 'r) Expr.t -> ('row, 'r) t

  (** Capture a constant in the current AST. For changing input in a static
      statement, use [expr] with an expression declared through [Parameters]. *)
  val value : ('row, 'base, 'value) Column.t -> 'value -> ('row, 'r) t

  (** SQL DEFAULT excludes SQLite, including when used inside a VALUES row. *)
  val default : ('row, 'base, 'value) Column.t -> ('row, [> `Not_sqlite ]) t

  (** None omits the assignment. Some None writes SQL NULL to a nullable column.
      Omitted entries do not count toward duplicate or nonempty checks. *)
  val value_opt : ('row, 'base, 'value) Column.t -> 'value option -> ('row, 'r) t

  (** Omit the assignment for [None]; otherwise use [expr]. An expression
      containing SQL [NULL] still counts as a present assignment. *)
  val expr_opt
    :  ('row, 'base, 'value) Column.t
    -> ('value, 'r) Expr.t option
    -> ('row, 'r) t
end

(** Immutable INSERT builders. *)
module Insert : sig
  (** An INSERT builder. The compiler rejects empty rows, duplicate target
      columns, different column sets across VALUES rows, and mixing VALUES
      assignments with a SELECT source. Values passed to [Assignment.value] are
      current-AST constants encoded as bind values. *)
  type ('row, +'requirements) t

  (** Non-empty ordered target columns for [from_select]. The order must match
      the SQL projection of the SELECT. All columns belong to the same phantom
      row type; compilation also checks their table descriptor, uniqueness,
      and exact database types, including nullability and mapped codecs. *)
  module Columns : sig
    (** An ordered nonempty target list. The compiler checks uniqueness and
        exact correspondence with the SELECT projection. *)
    type 'row t

    (** Start a nonempty ordered target list. *)
    val column : ('row, 'base, 'value) Column.t -> 'row t

    (** Append a target column without changing the preceding order. *)
    val add : ('row, 'base, 'value) Column.t -> 'row t -> 'row t
  end

  (** Non-empty columns identifying a unique key. The database checks that a
      matching unique index or constraint exists. Every column carries the
      same phantom row type as the INSERT target; compilation also verifies
      that its owning table descriptor matches the target table. *)
  module Conflict_target : sig
    (** An ordered nonempty conflict key. Existence of a matching unique
        constraint or index is checked by the database. *)
    type 'row t

    (** Start a conflict target with one column. *)
    val column : ('row, 'base, 'value) Column.t -> 'row t

    (** Append a column to a composite conflict target. Ordering is preserved;
        compilation rejects duplicate columns. *)
    val add : ('row, 'base, 'value) Column.t -> 'row t -> 'row t
  end

  (** An INSERT paired with a conflict target and awaiting an action. *)
  type ('row, +'requirements) conflict

  (** Immutable assignments and an optional predicate for the conflicting row. *)
  module Conflict_update : sig
    (** An update action for one target table. *)
    type ('row, +'requirements) t

    (** Start without assignments or a predicate. Compilation rejects an
        action that still has no assignments after optional fields are omitted. *)
    val empty : ('row, 'requirements) t

    (** Append assignments in order. Target ownership, SQL types, source scope,
        duplicates, and nonemptiness are checked during compilation. *)
    val set : ('row, 'r) Assignment.t list -> ('row, 'r) t -> ('row, 'r) t

    (** Restrict the conflict update. Repeated calls combine with SQL AND.
        Without a predicate, every conflicting row is updated. FALSE or NULL
        skips the update and produces no RETURNING row. This predicate does
        not filter successful inserts. Aggregates owned by this update are
        rejected, including inside correlated subqueries; local subquery
        aggregates remain allowed. *)
    val where
      :  'requirements Condition.t
      -> ('row, 'requirements) t
      -> ('row, 'requirements) t
  end

  (** Start an INSERT containing one empty row. *)
  val into : 'row Table.t -> ('row, 'requirements) t

  (** Append assignments to the current VALUES row. Empty rows, duplicate
      columns, foreign descriptors, and out-of-scope expressions are rejected
      during compilation. Omitted assignments contribute no column. *)
  val values : ('row, 'r) Assignment.t list -> ('row, 'r) t -> ('row, 'r) t

  (** Each row must assign the same nonempty column set. Row order and the
      first row's column order are preserved. *)
  val rows : 'row Table.t -> ('row, 'r) Assignment.t list list -> ('row, 'r) t

  (** Replace the untouched empty VALUES row with a SELECT source. The SELECT
      may contain CTEs or set operations, but cannot refer to the INSERT target
      without introducing it as its own source. Compilation checks target
      ownership, uniqueness, and ordered database types, including nullability
      and mapped codec identity. Mixing this source with [values] or
      [rows] is rejected; conflict actions and [returning] remain available. *)
  val from_select
    :  'row Columns.t
    -> ('result, Result_query.select, 'cardinality, 'requirements) Result_query.t
    -> ('row, 'requirements) t
    -> ('row, 'requirements) t

  (** Ignore rows rejected by a unique or exclusion conflict. PostgreSQL and
      SQLite both render [ON CONFLICT DO NOTHING]; other integrity errors still
      fail through the execution adapter. *)
  val on_conflict_do_nothing : ('row, 'requirements) t -> ('row, 'requirements) t

  (** Select a non-empty conflict target. The result must be completed with
      [do_nothing] or [do_update] before it can be finalized. *)
  val on_conflict
    :  'row Conflict_target.t
    -> ('row, 'requirements) t
    -> ('row, 'requirements) conflict

  (** Ignore a conflict matching the selected target. *)
  val do_nothing : ('row, 'requirements) conflict -> ('row, 'requirements) t

  (** Update the conflicting row. The callback receives the proposed
      [excluded] row and current [existing] row. Compilation rejects an empty
      or duplicate assignment list and references outside these two rows.
      The [excluded] reference is scoped to this action and cannot appear in
      VALUES or RETURNING. PostgreSQL rejects a multi-row
      UPSERT that updates the same conflicting row twice. *)
  val do_update
    :  (existing:'row Table_ref.t
        -> excluded:'row Table_ref.t
        -> ('row, 'requirements) Conflict_update.t)
    -> ('row, 'requirements) conflict
    -> ('row, 'requirements) t

  (** Finish an INSERT without returned rows. Compilation rejects an empty or
      duplicate assignment list. *)
  val command : ('row, 'requirements) t -> 'requirements Command.t

  (** Finish an INSERT with a typed [RETURNING] projection. DML does not carry
      a row-count proof, so the result cardinality is [Cardinality.many]. Use
      [Statement.with_parameters] with [parameters.expect_one] or
      [parameters.expect_optional] when an application invariant expects fewer
      rows. Aggregates owned by this INSERT are rejected, including inside
      correlated subqueries; local subquery aggregates are allowed. *)
  val returning
    :  ('row Table_ref.t -> ('result, 'requirements) Projection.t)
    -> ('row, 'requirements) t
    -> ('result, Result_query.returning, Cardinality.many, 'requirements) Result_query.t
end

(** Immutable UPDATE builders with type-level row-scope authorization. *)
module Update : sig
  (** Marker for an UPDATE that cannot yet be finalized. *)
  type unscoped

  (** Marker for an UPDATE authorized by [where] or [all_rows]. *)
  type scoped

  (** Only builders scoped by [where] or [all_rows] can be finalized. *)
  type ('row, 'scope, +'requirements) t

  (** Start an UPDATE without assignments or row scope. *)
  val table : 'row Table.t -> ('row, unscoped, 'requirements) t

  (** Append assignments, retaining the row-scope proof. Source scope,
      SQL types, column ownership, duplicates, and nonemptiness are checked
      during compilation. *)
  val set : ('row, 'r) Assignment.t list -> ('row, 'scope, 'r) t -> ('row, 'scope, 'r) t

  (** Explicitly assign a nullable expression to a non-nullable column.
      SQL [NULL] is preserved; constraint violations are execution errors
      returned through the adapter's existing error channel. *)
  val set_nullable_expr
    :  ('row, 'a, 'a) Column.t
    -> ('a option, 'r) Expr.t
    -> ('row, 'scope, 'r) t
    -> ('row, 'scope, 'r) t

  (** Expose the existing target reference for correlated expressions without
      adding a SQL source. Row authorization still requires [where] or [all_rows]. *)
  val with_target
    :  f:('row Table_ref.t -> ('row, 'scope, 'r) t -> ('row, 'new_scope, 'r) t)
    -> ('row, 'scope, 'r) t
    -> ('row, 'new_scope, 'r) t

  (** Add one table to [UPDATE ... FROM] and configure the update while its
      reference is in lexical scope. The callback receives the target, the new
      source, and the current immutable builder. Repeated calls append sources. *)
  val from
    :  'source Table.t
    -> f:
         ('row Table_ref.t
          -> 'source Table_ref.t
          -> ('row, 'scope, 'requirements) t
          -> ('row, 'new_scope, 'requirements) t)
    -> ('row, 'scope, 'requirements) t
    -> ('row, 'new_scope, 'requirements) t

  (** Add a typed derived relation to [UPDATE ... FROM]. *)
  val from_derived
    :  ('source, 'requirements) Derived_table.t
    -> f:
         ('row Table_ref.t
          -> 'source Table_ref.t
          -> ('row, 'scope, 'requirements) t
          -> ('row, 'new_scope, 'requirements) t)
    -> ('row, 'scope, 'requirements) t
    -> ('row, 'new_scope, 'requirements) t

  (** Add a relation built by [Query.select_relation] to [UPDATE ... FROM]. *)
  val from_relation
    :  ('fields, 'nullable_fields, 'requirements) Derived_table.inferred
    -> f:
         ('row Table_ref.t
          -> 'fields
          -> ('row, 'scope, 'requirements) t
          -> ('row, 'new_scope, 'requirements) t)
    -> ('row, 'scope, 'requirements) t
    -> ('row, 'new_scope, 'requirements) t

  (** Add a CTE handle in lexical scope to [UPDATE ... FROM]. *)
  val from_cte
    :  'source Cte.t
    -> f:
         ('row Table_ref.t
          -> 'source Table_ref.t
          -> ('row, 'scope, 'requirements) t
          -> ('row, 'new_scope, 'requirements) t)
    -> ('row, 'scope, 'requirements) t
    -> ('row, 'new_scope, 'requirements) t

  (** Add a row predicate and mark the UPDATE as scoped. Repeated calls combine
      predicates with SQL [AND]. Aggregates owned by this UPDATE are rejected,
      including inside correlated subqueries; local subquery aggregates are
      allowed. *)
  val where
    :  ('row Table_ref.t -> 'requirements Condition.t)
    -> ('row, 'scope, 'requirements) t
    -> ('row, scoped, 'requirements) t

  (** Explicitly authorize updating every row, removing any previous filter. *)
  val all_rows : ('row, 'scope, 'requirements) t -> ('row, scoped, 'requirements) t

  (** Finish a scoped UPDATE without returned rows. Compilation rejects an
      empty or duplicate assignment list. *)
  val command : ('row, scoped, 'requirements) t -> 'requirements Command.t

  (** Finish a scoped UPDATE with a typed [RETURNING] projection. The result
      cardinality is [Cardinality.many], even when the predicate is expected to
      identify a unique row. Aggregates owned by this UPDATE are rejected,
      including inside correlated subqueries; local subquery aggregates are
      allowed. *)
  val returning
    :  ('row Table_ref.t -> ('result, 'requirements) Projection.t)
    -> ('row, scoped, 'requirements) t
    -> ('result, Result_query.returning, Cardinality.many, 'requirements) Result_query.t
end

(** Immutable DELETE builders with type-level row-scope authorization. *)
module Delete : sig
  (** Marker for a DELETE that cannot yet be finalized. *)
  type unscoped

  (** Marker for a DELETE authorized by [where] or [all_rows]. *)
  type scoped

  (** Only builders scoped by [where] or [all_rows] can be finalized. *)
  type ('row, 'scope, +'requirements) t

  (** Start a DELETE without row scope. *)
  val from : 'row Table.t -> ('row, unscoped, 'requirements) t

  (** Add a row predicate and mark the DELETE as scoped. Repeated calls combine
      predicates with SQL [AND]. Aggregates owned by this DELETE are rejected,
      including inside correlated subqueries; local subquery aggregates are
      allowed. *)
  val where
    :  ('row Table_ref.t -> 'requirements Condition.t)
    -> ('row, 'scope, 'requirements) t
    -> ('row, scoped, 'requirements) t

  (** Explicitly authorize deleting every row, removing any previous filter. *)
  val all_rows : ('row, 'scope, 'requirements) t -> ('row, scoped, 'requirements) t

  (** Finish a scoped DELETE without returned rows. *)
  val command : ('row, scoped, 'requirements) t -> 'requirements Command.t

  (** Finish a scoped DELETE with a typed [RETURNING] projection. The result
      cardinality is [Cardinality.many]. Aggregates owned by this DELETE are
      rejected, including inside correlated subqueries; local subquery
      aggregates are allowed. *)
  val returning
    :  ('row Table_ref.t -> ('result, 'requirements) Projection.t)
    -> ('row, scoped, 'requirements) t
    -> ('result, Result_query.returning, Cardinality.many, 'requirements) Result_query.t
end

(** Immutable MERGE builders for PostgreSQL 17 or later. A MERGE compiles to
    one atomic statement; its concurrent behavior remains PostgreSQL's MERGE
    behavior. The compiler checks source scope, target assignments, and branch
    reachability. SQLite is excluded by the requirement established by [into]. *)
module Merge : sig
  (** Marker for a builder awaiting its sole USING source. *)
  type without_source

  (** Marker for a builder awaiting its ON condition. *)
  type without_on

  (** Marker for a builder whose USING source and ON condition are established. *)
  type ready

  (** ['source_ctx] retains the source reference or inferred field structure
      for [returning]. Only [ready] builders can accept branches or finish. *)
  type ('row, 'source_ctx, 'stage, +'requirements) t

  (** Start with a base-table target. USING and ON must be established before
      finalization; an empty branch list is a compilation error. *)
  val into : 'row Table.t -> ('row, unit, without_source, [> `Not_sqlite ]) t

  (** Establish the sole source table. The callback receives the target,
      source, and builder awaiting ON, and returns a ready builder. *)
  val using
    :  'source Table.t
    -> f:
         ('row Table_ref.t
          -> 'source Table_ref.t
          -> ('row, 'source Table_ref.t, without_on, 'requirements) t
          -> ('row, 'source Table_ref.t, ready, 'requirements) t)
    -> ('row, unit, without_source, 'requirements) t
    -> ('row, 'source Table_ref.t, ready, 'requirements) t

  (** Establish a descriptor-based derived source independent of the target.
      Its SELECT may contain its own CTEs, including recursive CTEs. *)
  val using_derived
    :  ('source, 'requirements) Derived_table.t
    -> f:
         ('row Table_ref.t
          -> 'source Table_ref.t
          -> ('row, 'source Table_ref.t, without_on, 'requirements) t
          -> ('row, 'source Table_ref.t, ready, 'requirements) t)
    -> ('row, unit, without_source, 'requirements) t
    -> ('row, 'source Table_ref.t, ready, 'requirements) t

  (** Establish a source built by [Query.select_relation], exposing its
      inferred field structure to the callback. *)
  val using_relation
    :  ('fields, 'nullable_fields, 'requirements) Derived_table.inferred
    -> f:
         ('row Table_ref.t
          -> 'fields
          -> ('row, 'fields, without_on, 'requirements) t
          -> ('row, 'fields, ready, 'requirements) t)
    -> ('row, unit, without_source, 'requirements) t
    -> ('row, 'fields, ready, 'requirements) t

  (** Establish typed VALUES as the source; cells remain bind parameters. *)
  val using_values
    :  ('source, 'requirements) Values.t
    -> f:
         ('row Table_ref.t
          -> 'source Table_ref.t
          -> ('row, 'source Table_ref.t, without_on, 'requirements) t
          -> ('row, 'source Table_ref.t, ready, 'requirements) t)
    -> ('row, unit, without_source, 'requirements) t
    -> ('row, 'source Table_ref.t, ready, 'requirements) t

  (** Establish a CTE source in the lexical scope of [Cte.with_command] or
      [Cte.with_result]. This references its definition without attaching it. *)
  val using_cte
    :  'source Cte.t
    -> f:
         ('row Table_ref.t
          -> 'source Table_ref.t
          -> ('row, 'source Table_ref.t, without_on, 'requirements) t
          -> ('row, 'source Table_ref.t, ready, 'requirements) t)
    -> ('row, unit, without_source, 'requirements) t
    -> ('row, 'source Table_ref.t, ready, 'requirements) t

  (** Establish a CTE source with inferred fields. The WITH attached directly
      to MERGE cannot be recursive; an enclosing SELECT may supply a recursive
      handle to a MERGE CTE body. *)
  val using_cte_relation
    :  ('fields, 'nullable_fields, 'requirements) Cte.inferred
    -> f:
         ('row Table_ref.t
          -> 'fields
          -> ('row, 'fields, without_on, 'requirements) t
          -> ('row, 'fields, ready, 'requirements) t)
    -> ('row, unit, without_source, 'requirements) t
    -> ('row, 'fields, ready, 'requirements) t

  (** Set the match condition. It sees target and source and may be supplied
      exactly once. FALSE and NULL both mean that the source row is unmatched. *)
  val on
    :  'requirements Condition.t
    -> ('row, 'source_ctx, without_on, 'requirements) t
    -> ('row, 'source_ctx, ready, 'requirements) t

  (** Append a matched UPDATE. Branches are considered in the order added and
      only the first applicable branch runs. The condition sees both sources.
      A branch without [condition] must be the last of its matched kind. *)
  val when_matched_update
    :  ?condition:'requirements Condition.t
    -> ('row, 'requirements) Assignment.t list
    -> ('row, 'source_ctx, ready, 'requirements) t
    -> ('row, 'source_ctx, ready, 'requirements) t

  (** Append a matched DELETE with an optional condition on target and source. *)
  val when_matched_delete
    :  ?condition:'requirements Condition.t
    -> ('row, 'source_ctx, ready, 'requirements) t
    -> ('row, 'source_ctx, ready, 'requirements) t

  (** Append a matched action which changes no row. *)
  val when_matched_do_nothing
    :  ?condition:'requirements Condition.t
    -> ('row, 'source_ctx, ready, 'requirements) t
    -> ('row, 'source_ctx, ready, 'requirements) t

  (** Append an unmatched INSERT. Its condition and values see only source;
      target references, including inside subqueries, are compilation errors.
      A branch without [condition] must be the last of its unmatched kind. *)
  val when_not_matched_insert
    :  ?condition:'requirements Condition.t
    -> ('row, 'requirements) Assignment.t list
    -> ('row, 'source_ctx, ready, 'requirements) t
    -> ('row, 'source_ctx, ready, 'requirements) t

  (** Append an unmatched action which changes no row. Its condition sees
      only source. *)
  val when_not_matched_do_nothing
    :  ?condition:'requirements Condition.t
    -> ('row, 'source_ctx, ready, 'requirements) t
    -> ('row, 'source_ctx, ready, 'requirements) t

  (** Finish one atomic MERGE without returned rows. *)
  val command : ('row, 'source_ctx, ready, 'requirements) t -> 'requirements Command.t

  (** Finish with a typed RETURNING projection of target and source. Only
      changed rows produce results; DO NOTHING produces no RETURNING row.
      Cardinality remains [Cardinality.many]. A completed MERGE can also be
      the body of [Postgresql.Cte.returning]. *)
  val returning
    :  ('row Table_ref.t -> 'source_ctx -> ('result, 'requirements) Projection.t)
    -> ('row, 'source_ctx, ready, 'requirements) t
    -> ('result, Result_query.returning, Cardinality.many, 'requirements) Result_query.t
end

(** Supported SQL dialects. *)
module Dialect : sig
  (** SQL rendering rules selected during pure compilation. *)
  type t =
    | Postgresql (** PostgreSQL quoting and [$n] placeholders. *)
    | Sqlite (** SQLite quoting and [?n] placeholders. *)
  [@@deriving sexp_of]

  (** No excluded dialect. *)
  type portable = []

  (** PostgreSQL-only expressions exclude SQLite. *)
  type postgresql =
    [ `Not_sqlite (** Exclude SQLite from the expression or statement requirements. *) ]

  (** SQLite-only expressions exclude PostgreSQL. *)
  type sqlite =
    [ `Not_postgres
      (** Exclude PostgreSQL from the expression or statement requirements. *)
    ]

  (** A statement compiled for both dialects. *)
  type both =
    [ `Postgresql (** A plan compiled for PostgreSQL. *)
    | `Sqlite (** A plan compiled for SQLite. *)
    ]

  (** Relate excluded dialects in a query to the dialects compiled for its
      statement. *)
  type (_, _) supports =
    | Portable : (portable, both) supports
    (** Compile the same portable AST for PostgreSQL and SQLite. *)
    | Concrete_postgresql : (postgresql, [ `Postgresql ]) supports
    (** Compile only for PostgreSQL. *)
    | Concrete_sqlite : (sqlite, [ `Sqlite ]) supports (** Compile only for SQLite. *)

  (** Evidence for compiling a portable statement for both supported dialects. *)
  val portable : (portable, both) supports

  (** Evidence for compiling a PostgreSQL-only statement. *)
  val postgresql : (postgresql, [ `Postgresql ]) supports

  (** Evidence for compiling a SQLite-only statement. *)
  val sqlite : (sqlite, [ `Sqlite ]) supports

  (** Return the stable lowercase dialect name used in diagnostics. *)
  val to_string : t -> string
end

(** PostgreSQL-specific builders. Using one excludes SQLite from the resulting
    statement. *)
module Postgresql : sig
  (** Concatenate text values with PostgreSQL [string_agg]. The aggregate
      returns [None] for an empty group or when every input is [NULL]. Values
      are concatenated in database order unless [order_by] is supplied. *)
  val string_agg
    :  ?order_by:'r Aggregate_order.t list
    -> delimiter:(string, ([> `Not_sqlite ] as 'r)) Expr.t
    -> (string, 'r) Expr.t
    -> (string option, 'r) Expr.t

  (** As [string_agg], accepting a nullable input expression. SQL [NULL]
      values are ignored by the aggregate. *)
  val string_agg_nullable
    :  ?order_by:'r Aggregate_order.t list
    -> delimiter:(string, ([> `Not_sqlite ] as 'r)) Expr.t
    -> (string option, 'r) Expr.t
    -> (string option, 'r) Expr.t

  (** PostgreSQL exact aggregates and numeric conversions. Each constructor
      marks its query as PostgreSQL-only. [AVG], [SUM], [MIN], and [MAX]
      return [None] for empty or entirely null groups. *)
  module Numeric : sig
    (** Average non-null values; empty or entirely null inputs yield [None]. *)
    val avg_int : (int, ([> `Not_sqlite ] as 'r)) Expr.t -> (Decimal.t option, 'r) Expr.t

    (** Average non-null values; empty or entirely null inputs yield [None]. *)
    val avg_int_nullable
      :  (int option, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Expr.t

    (** Average non-null values; empty or entirely null inputs yield [None]. *)
    val avg_int64
      :  (int64, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Expr.t

    (** Average non-null values; empty or entirely null inputs yield [None]. *)
    val avg_int64_nullable
      :  (int64 option, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Expr.t

    (** Average non-null values; empty or entirely null inputs yield [None]. *)
    val avg_numeric
      :  (Decimal.t, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Expr.t

    (** Average non-null values; empty or entirely null inputs yield [None]. *)
    val avg_numeric_nullable
      :  (Decimal.t option, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Expr.t

    (** SQL numeric CAST with provider-defined rounding, overflow and precision. *)
    val cast_int_to_numeric
      :  (int, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t, 'r) Expr.t

    (** SQL numeric CAST with provider-defined rounding, overflow and precision. Preserves SQL [NULL]. *)
    val cast_int_to_numeric_nullable
      :  (int option, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Expr.t

    (** SQL numeric CAST with provider-defined rounding, overflow and precision. *)
    val cast_int64_to_numeric
      :  (int64, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t, 'r) Expr.t

    (** SQL numeric CAST with provider-defined rounding, overflow and precision. Preserves SQL [NULL]. *)
    val cast_int64_to_numeric_nullable
      :  (int64 option, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Expr.t

    (** SQL numeric CAST with provider-defined rounding, overflow and precision. *)
    val cast_float_to_numeric
      :  (float, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t, 'r) Expr.t

    (** SQL numeric CAST with provider-defined rounding, overflow and precision. Preserves SQL [NULL]. *)
    val cast_float_to_numeric_nullable
      :  (float option, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Expr.t

    (** SQL numeric CAST with provider-defined rounding, overflow and precision. *)
    val cast_numeric_to_int
      :  (Decimal.t, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (int, 'r) Expr.t

    (** SQL numeric CAST with provider-defined rounding, overflow and precision. Preserves SQL [NULL]. *)
    val cast_numeric_to_int_nullable
      :  (Decimal.t option, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (int option, 'r) Expr.t

    (** SQL numeric CAST with provider-defined rounding, overflow and precision. *)
    val cast_numeric_to_int64
      :  (Decimal.t, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (int64, 'r) Expr.t

    (** SQL numeric CAST with provider-defined rounding, overflow and precision. Preserves SQL [NULL]. *)
    val cast_numeric_to_int64_nullable
      :  (Decimal.t option, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (int64 option, 'r) Expr.t

    (** SQL numeric CAST with provider-defined rounding, overflow and precision. *)
    val cast_numeric_to_float
      :  (Decimal.t, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (float, 'r) Expr.t

    (** SQL numeric CAST with provider-defined rounding, overflow and precision. Preserves SQL [NULL]. *)
    val cast_numeric_to_float_nullable
      :  (Decimal.t option, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (float option, 'r) Expr.t

    (** Sum [bigint] values without [int64] overflow in the result. *)
    val sum_int64
      :  (int64, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Expr.t

    (** As [sum_int64], accepting nullable input. *)
    val sum_int64_nullable
      :  (int64 option, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Expr.t

    (** Sum exact [numeric] values. *)
    val sum_numeric
      :  (Decimal.t, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Expr.t

    (** As [sum_numeric], accepting nullable input. *)
    val sum_numeric_nullable
      :  (Decimal.t option, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Expr.t

    (** Minimum non-null [numeric] value. *)
    val min_numeric
      :  (Decimal.t, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Expr.t

    (** Maximum non-null [numeric] value. *)
    val max_numeric
      :  (Decimal.t, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Expr.t

    (** As [min_numeric], accepting nullable input. *)
    val min_numeric_nullable
      :  (Decimal.t option, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Expr.t

    (** As [max_numeric], accepting nullable input. *)
    val max_numeric_nullable
      :  (Decimal.t option, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Expr.t
  end

  (** [Numeric] aggregates packaged for [Query.aggregate_one]. These retain
      the SQLite exclusion and can be combined with
      [Aggregate_projection.Let_syntax]. *)
  module Numeric_projection : sig
    (** Average non-null values; empty or entirely null inputs yield [None]. *)
    val avg_int
      :  (int, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Aggregate_projection.t

    (** Average non-null values; empty or entirely null inputs yield [None]. *)
    val avg_int_nullable
      :  (int option, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Aggregate_projection.t

    (** Average non-null values; empty or entirely null inputs yield [None]. *)
    val avg_int64
      :  (int64, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Aggregate_projection.t

    (** Average non-null values; empty or entirely null inputs yield [None]. *)
    val avg_int64_nullable
      :  (int64 option, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Aggregate_projection.t

    (** Average non-null values; empty or entirely null inputs yield [None]. *)
    val avg_numeric
      :  (Decimal.t, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Aggregate_projection.t

    (** Average non-null values; empty or entirely null inputs yield [None]. *)
    val avg_numeric_nullable
      :  (Decimal.t option, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Aggregate_projection.t

    (** Sum [bigint] values into an exact [numeric] result. *)
    val sum_int64
      :  (int64, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Aggregate_projection.t

    (** As [sum_int64], accepting nullable input. *)
    val sum_int64_nullable
      :  (int64 option, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Aggregate_projection.t

    (** Sum exact [numeric] values. *)
    val sum_numeric
      :  (Decimal.t, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Aggregate_projection.t

    (** As [sum_numeric], accepting nullable input. *)
    val sum_numeric_nullable
      :  (Decimal.t option, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Aggregate_projection.t

    (** Minimum non-null [numeric] value. *)
    val min_numeric
      :  (Decimal.t, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Aggregate_projection.t

    (** Maximum non-null [numeric] value. *)
    val max_numeric
      :  (Decimal.t, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Aggregate_projection.t

    (** As [min_numeric], accepting nullable input. *)
    val min_numeric_nullable
      :  (Decimal.t option, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Aggregate_projection.t

    (** As [max_numeric], accepting nullable input. *)
    val max_numeric_nullable
      :  (Decimal.t option, ([> `Not_sqlite ] as 'r)) Expr.t
      -> (Decimal.t option, 'r) Aggregate_projection.t
  end

  (** PostgreSQL SELECT clauses, including locking, nullable pagination
      and duplicate-preserving set operations. *)
  module Query : sig
    (** A query-local table occurrence selected by [for_update]. *)
    type target

    (** Designate a table occurrence for [FOR UPDATE OF]. The compiler checks
        that it belongs to this SELECT and is not on the nullable side of an
        outer join. *)
    val target : 'row Table_ref.t -> target

    (** Add [FOR UPDATE], optionally limited to the table occurrences returned
        by [of_]. [skip_locked] defaults to [false]. The builder may be called
        before or after [ORDER BY], [LIMIT], and [OFFSET]; SQL places locking
        last. An explicit empty [of_] or a SELECT without lockable rows is
        rejected at compilation. [OFFSET] rows are also locked by PostgreSQL.
        [SKIP LOCKED] cannot be combined with [FETCH ... WITH TIES]. *)
    val for_update
      :  ?of_:('ctx -> target list)
      -> ?skip_locked:bool
      -> ('ctx, 'grouping, 'cardinality, ([> `Not_sqlite ] as 'requirements)) Query.t
      -> ('ctx, 'grouping, 'cardinality, 'requirements) Query.t

    (** Add [HAVING] before [GROUP BY]. PostgreSQL treats the input as one
        aggregate group; portable [Query.having] requires [Query.grouped]. The
        existing cardinality bound is preserved, but
        [Query.select_exactly_one] rejects ungrouped [HAVING] because it can
        remove the aggregate row. *)
    val having
      :  ('ctx -> 'requirements Condition.t)
      -> ( 'ctx
           , Query.ungrouped
           , 'cardinality
           , ([> `Not_sqlite ] as 'requirements) )
           Query.t
      -> ('ctx, Query.ungrouped, 'cardinality, 'requirements) Query.t

    (** Set PostgreSQL [FETCH FIRST n ROWS WITH TIES]. The count is rendered as
        a bind parameter, and the compiler rejects negative values. The final
        query must have at least one [ORDER BY] key; all keys together
        determine ties. The compiler checks this after the builder is
        complete. A later row limit replaces this clause. Since tied rows can
        extend the requested count, this resets cardinality to
        [Cardinality.many]. *)
    val fetch_with_ties
      :  int
      -> ('ctx, 'grouping, 'cardinality, ([> `Not_sqlite ] as 'requirements)) Query.t
      -> ('ctx, 'grouping, Cardinality.many, 'requirements) Query.t

    (** As [fetch_with_ties], using a statement parameter validated as
        non-negative before execution. *)
    val fetch_with_ties_param
      :  'requirements Pagination_parameter.t
      -> ('ctx, 'grouping, 'cardinality, ([> `Not_sqlite ] as 'requirements)) Query.t
      -> ('ctx, 'grouping, Cardinality.many, 'requirements) Query.t

    (** Set [LIMIT] from a nullable runtime parameter. PostgreSQL treats [NULL]
        as an unlimited row count. The unknown count resets the cardinality
        proof to [Cardinality.many]. *)
    val limit_param_opt
      :  'requirements Pagination_parameter.optional
      -> ('ctx, 'grouping, 'cardinality, ([> `Not_sqlite ] as 'requirements)) Query.t
      -> ('ctx, 'grouping, Cardinality.many, 'requirements) Query.t

    (** Set [OFFSET] from a nullable runtime parameter. PostgreSQL treats [NULL]
        as zero skipped rows. An existing cardinality bound is preserved. *)
    val offset_param_opt
      :  'requirements Pagination_parameter.optional
      -> ('ctx, 'grouping, 'cardinality, ([> `Not_sqlite ] as 'requirements)) Query.t
      -> ('ctx, 'grouping, 'cardinality, 'requirements) Query.t

    (** PostgreSQL's duplicate-preserving [INTERSECT ALL]. It resets result
        cardinality to [Cardinality.many]. The optional [order_by] orders the
        rows by selected output fields using checked SQL identifiers. *)
    val intersect_all
      :  ?order_by:(Identifier.t * [ `Asc | `Desc ]) list
      -> ( 'result
           , Result_query.select
           , 'left_cardinality
           , ([> `Not_sqlite ] as 'requirements) )
           Result_query.t
      -> ('result, Result_query.select, 'right_cardinality, 'requirements) Result_query.t
      -> ('result, Result_query.select, Cardinality.many, 'requirements) Result_query.t

    (** Return duplicate-preserving left rows absent from the right operand
        with [EXCEPT ALL]. The optional [order_by] orders the combined rows by
        selected output fields using checked SQL identifiers. *)
    val except_all
      :  ?order_by:(Identifier.t * [ `Asc | `Desc ]) list
      -> ( 'result
           , Result_query.select
           , 'left_cardinality
           , ([> `Not_sqlite ] as 'requirements) )
           Result_query.t
      -> ('result, Result_query.select, 'right_cardinality, 'requirements) Result_query.t
      -> ('result, Result_query.select, Cardinality.many, 'requirements) Result_query.t
  end

  (** Data-modifying CTE definitions restricted to the outermost PostgreSQL
      WITH scope. Referenced relations still use ordinary typed CTE descriptors. *)
  module Cte : sig
    (** Define a data-modifying CTE with [RETURNING]. The CTE relation is
        described by [table] and [columns], and may be used by the enclosing
        PostgreSQL statement. The input result's cardinality is irrelevant to
        the CTE relation and is not exposed by [Cte.t]. MERGE bodies require
        PostgreSQL 17 or later. Data-modifying CTEs must appear in the
        outermost statement WITH. *)
    val returning
      :  table:'row Table.t
      -> columns:
           ('row Table_ref.t
            -> ('columns, ([> `Not_sqlite ] as 'requirements)) Projection.t)
      -> ('result, Result_query.returning, 'cardinality, 'requirements) Result_query.t
      -> ('row Cte.t, 'requirements) Cte.definition

    (** Define a data-modifying CTE used only for its effect. MERGE bodies
        require PostgreSQL 17 or later. Data-modifying CTEs must appear in the
        outermost statement WITH. *)
    val command
      :  ([> `Not_sqlite ] as 'requirements) Command.t
      -> (unit, 'requirements) Cte.definition
  end

  (** PostgreSQL expression operators whose semantics require native arrays. *)
  module Expr : sig
    (** Compare a scalar with an array using PostgreSQL [= ANY]. An empty array
        matches no rows; [NULL] elements retain SQL three-valued semantics.
        Compilation checks that the scalar SQL type matches the array element
        SQL type, independently of mapped codec identity. *)
    val equals_any
      :  ('a, ([> `Not_sqlite ] as 'requirements)) Expr.t
      -> ('a Pg_array.t, 'requirements) Expr.t
      -> 'requirements Condition.t

    (** As [equals_any], with a one-dimensional list array descriptor. *)
    val equals_any_list
      :  ('a, ([> `Not_sqlite ] as 'requirements)) Expr.t
      -> ('a list, 'requirements) Expr.t
      -> 'requirements Condition.t
  end
end

(** Portable integrity errors reported by execution adapters. Object names are
    diagnostic fields from the database, not identities inferred from a query. *)
module Constraint_error : sig
  (** Portable integrity categories. Classification comes from driver
      diagnostics; it is not inferred from the statement being executed. *)
  type kind =
    | Unique (** A unique key or primary-key constraint was violated. *)
    | Foreign_key (** A referencing or referenced row violates a foreign key. *)
    | Not_null (** SQL NULL was supplied where it is forbidden. *)
    | Check (** A CHECK constraint rejected the row. *)
    | Restrict (** A referenced row cannot be changed because of a restriction. *)
    | Exclusion (** A PostgreSQL exclusion constraint rejected the row. *)
    | Other (** An integrity violation without a more specific classification. *)

  (** Any diagnostic field may be absent. In particular, SQLite usually does
      not identify the violated foreign key. Messages and details may contain
      database values; applications choose how to log or display them. *)
  type t =
    { kind : kind (** Portable integrity category reported by the adapter. *)
    ; message : string (** Driver diagnostic for logging, not for matching. *)
    ; sqlstate : string option (** SQLSTATE reported by the database, when available. *)
    ; constraint_name : string option
      (** Reported constraint name; absent names are not inferred. *)
    ; schema_name : string option (** Reported schema containing the violated object. *)
    ; table_name : string option (** Reported table containing the violated object. *)
    ; column_name : string option (** Reported column involved in the violation. *)
    ; detail : string option (** Optional backend detail; may contain database values. *)
    ; hint : string option (** Optional backend suggestion; intended for diagnostics. *)
    }

  (** Construct diagnostics from fields reported by a backend. Omitted
      fields remain absent; no object names are inferred or validated here. *)
  val create
    :  ?sqlstate:string
    -> ?constraint_name:string
    -> ?schema_name:string
    -> ?table_name:string
    -> ?column_name:string
    -> ?detail:string
    -> ?hint:string
    -> kind:kind
    -> message:string
    -> unit
    -> t

  (** All supplied filters must match exactly. A requested name that the driver
      did not report returns [false]. Use schema/table filters when constraint
      names can repeat. With no filters, every constraint error matches. *)
  val matches
    :  ?kind:kind
    -> ?constraint_name:string
    -> ?schema_name:string
    -> ?table_name:string
    -> ?column_name:string
    -> t
    -> bool

  (** A human-readable category and message. Use structured fields to handle
      errors; the formatted message is not a stable machine-readable code. *)
  val to_string : t -> string
end

(** Errors returned by pure compilation. *)
module Compile_error : sig
  (** A structural error found after query normalization and before SQL is
      exposed to an adapter. *)
  type t =
    | Mismatched_sql_type of
        { context : string (** SQL operation or clause whose descriptors disagree. *)
        ; expected : string (** Required SQL descriptor, formatted for diagnostics. *)
        ; actual : string (** Encountered SQL descriptor, formatted for diagnostics. *)
        }
    (** Operands or an assignment have incompatible SQL types despite their
        compatible OCaml representations. Codec identity is not SQL identity. *)
    | Invalid_db_type of string
    (** A codec representation cannot preserve its OCaml values in SQL. *)
    | Invalid_raw_sql of string
    (** A raw template or hole violates the raw SQL construction contract. *)
    | Empty_projection
    (** SELECT or RETURNING has no SQL expression. Applicative constants alone
          do not form a valid projection. *)
    | Empty_values_columns (** A [VALUES] relation declares no output columns. *)
    | Empty_values_rows (** A [VALUES] relation contains no rows. *)
    | Foreign_source of
        { visible : int list (** Source identities available at the invalid expression. *)
        ; actual : int (** The source identity used by the invalid expression. *)
        }
    (** An expression uses a table occurrence outside its query scope.
          [visible] and [actual] are diagnostic source identities. *)
    | Negative_limit of int (** [Query.limit] received a negative value. *)
    | Negative_fetch_count of int
    (** [Postgresql.Query.fetch_with_ties] received a negative row count. *)
    | Negative_offset of int (** [Query.offset] received a negative value. *)
    | Fetch_with_ties_requires_order_by
    (** [FETCH FIRST WITH TIES] requires at least one final [ORDER BY] key. *)
    | Invalid_for_update of string
    (** The SELECT shape or requested lock targets cannot be locked. *)
    | Invalid_command_target
    (** A malformed command targets a derived, VALUES, or CTE source. *)
    | Empty_assignments of [ `Insert | `Update ]
    (** INSERT or UPDATE was finalized without assigning a column. *)
    | Empty_merge_branches (** MERGE was finalized without any WHEN branch. *)
    | Empty_merge_assignments of
        { branch : int (** One-based index of the empty branch. *)
        ; action : [ `Insert | `Update ]
          (** Action whose effective assignment list is empty. *)
        } (** A MERGE INSERT or UPDATE branch has no assignments. *)
    | Unreachable_merge_branch of
        { branch : int (** One-based index of the unreachable branch. *)
        ; kind : [ `Matched | `Not_matched ]
          (** Branch category already covered by an unconditional branch. *)
        } (** A branch follows an unconditional branch of the same kind. *)
    | Invalid_merge of string (** A MERGE violates a structural invariant. *)
    | Invalid_cte_placement
    (** A data-modifying CTE appears outside the outermost statement WITH. *)
    | Empty_insert_row of int
    (** A one-based row in a multi-row INSERT has no assignments. *)
    | Duplicate_assignment of Identifier.t
    (** The same target column was assigned more than once. *)
    | Mismatched_insert_columns of
        { row : int (** One-based index of the mismatched row. *)
        ; expected : Identifier.t list (** Columns established by the first row. *)
        ; actual : Identifier.t list (** Columns assigned by this row. *)
        }
    (** A multi-row INSERT contains different column sets. Ordering may differ
        and is normalized to the first row during rendering. *)
    | Missing_insert_source
    (** A malformed internal INSERT has neither VALUES rows nor a SELECT. *)
    | Mixed_insert_sources
    (** An INSERT builder combined VALUES assignments and a SELECT source. *)
    | Mismatched_insert_select_projection of
        { expected : string list (** Target-column fingerprints in declared order. *)
        ; actual : string list (** SELECT-output fingerprints in projection order. *)
        }
    (** Target columns and SELECT projection have different ordered database
        type fingerprints, including nullability and mapped codec identity. *)
    | Empty_conflict_target
    (** A malformed private AST contains an empty [ON CONFLICT] target. Public
        [Insert.Conflict_target] values are non-empty by construction. *)
    | Duplicate_conflict_target of Identifier.t
    (** The same column occurs more than once in a conflict target. *)
    | Invalid_conflict_target_source of
        { expected : int (** Source identity of the INSERT target. *)
        ; actual : int (** Source identity carried by the conflicting column. *)
        } (** A conflict target column belongs to another table source. *)
    | Empty_conflict_update (** [ON CONFLICT DO UPDATE] contains no assignments. *)
    | Invalid_assignment_source of
        { expected : int (** The source identity of the command target. *)
        ; actual : int (** The source identity stored in the malformed assignment. *)
        }
    (** An assignment column belongs to a table occurrence other than the
        command target. *)
    | Unsupported_operation of
        { operation : string (** Stable operation name used in diagnostics. *)
        ; dialect : Dialect.t (** Dialect selected for compilation. *)
        }
    (** The AST requests semantics unavailable in the selected dialect. The
        compiler reports this during lowering and does not render substitute
        SQL. *)
    | Aggregate_not_allowed of string
    (** An aggregate appears in a clause that does not allow it. The string
        names the rejected SQL clause. *)
    | Nested_aggregate (** One aggregate expression is used inside another aggregate. *)
    | Ungrouped_expression
    (** An aggregate query selects, orders, or filters by a non-aggregate
        expression whose columns are absent from [GROUP BY]. *)
    | Scalar_subquery_may_return_many_rows
    (** Scalar embedding requires an explicit [LIMIT 0/1] or an aggregate of
        the current SELECT without [GROUP BY]. [FETCH WITH TIES] does not prove
        an upper bound because tied rows may extend the requested count.
        Membership and existence subqueries are not subject to this restriction. *)
    | Exactly_one_query_not_proven
    (** [Query.select_exactly_one] requires an ungrouped aggregate without
        [HAVING], [OFFSET], a parameterized row limit, or a literal row limit
        below one. *)
    | Invalid_relation_column of int
    (** A relation output descriptor is not a direct column. The integer is
        its one-based position. *)
    | Duplicate_relation_column of Identifier.t
    (** A relation exposes one column name more than once. *)
    | Mismatched_relation_projection of
        { expected : string list (** Declared relation-column fingerprints in order. *)
        ; actual : string list (** Query-output fingerprints in projection order. *)
        }
    (** Relation descriptor and query output have different database-type
        sequences. *)
    | Mismatched_set_projection of
        { expected : string list (** Left operand output fingerprints. *)
        ; actual : string list (** Right operand output fingerprints. *)
        }
    (** The two operands of a set operation have different database-type
        sequences. *)
    | Invalid_set_order_field of
        { field : string (** Requested output name for final set ordering. *)
        ; matches : int (** Number of matching left-output fields; must be exactly one. *)
        }
    (** A final set-operation ordering field does not identify exactly one
        output field. *)
    | Mismatched_values_row_arity of
        { row : int (** One-based index of the mismatched row. *)
        ; expected : int (** Number of declared relation columns. *)
        ; actual : int (** Number of fields in this row. *)
        } (** A one-based row has a different field count from the relation. *)
    | Mismatched_values_row_types of
        { row : int (** One-based index of the mismatched row. *)
        ; expected : string list (** Declared column fingerprints in order. *)
        ; actual : string list (** This row's field fingerprints in order. *)
        }
    (** A one-based row has database types different from the declared
               columns, in projection order. *)
    | Unknown_cte of int (** A source refers to a CTE outside its lexical scope. *)
    | Invalid_recursive_reference of int
    (** The recursive term must use its own CTE exactly once as a top-level
        source. *)
    | Unsupported_multiset_field_type of
        { path : int list (** One-based field positions through nested collections. *)
        ; type_name : string (** Unsupported database representation. *)
        }
    (** A collection contains a field which cannot be represented by the
        portable JSON transport. *)
  [@@deriving sexp_of]

  (** Format a compilation error for a user. *)
  val pp : Formatter.t -> t -> unit

  (** Return a human-readable compilation error. *)
  val to_string : t -> string
end

(** Backend-independent affected-row results. *)
module Affected_rows : sig
  (** [Unknown] means that the backend cannot report the count, not that zero
      rows were affected. *)
  type t = Typed_sql_private.Affected_rows.t =
    | Known of int (** The backend reported an exact number of changed rows. *)
    | Unknown (** The backend completed the command but cannot report an exact count. *)

  (** Format an affected-row result. *)
  val pp : Formatter.t -> t -> unit
end

(** A concrete dialect selected for SQL rendering. The row bound allows a
    portable statement to be rendered in either dialect. *)
type 'supports sql_dialect =
  | Postgresql : [> `Postgresql ] sql_dialect (** Select PostgreSQL SQL rendering. *)
  | Sqlite : [> `Sqlite ] sql_dialect (** Select SQLite SQL rendering. *)

(** Opaque applicative value returned by a parameter declaration. Its SQL
    value becomes available only inside a mapping operation. *)
module Parameters : sig
  (** An applicative parameter declaration scoped to one statement input.
      Combining declarations shares their slots without evaluating SQL. *)
  type ('input, 'requirements, 'value) t

  (** Applicative operations on declarations. [return] allocates no slot;
      composition combines declarations from left to right, and [map] exposes
      their typed SQL values to the statement builder. *)
  include
    Applicative.S3
    with type ('value, 'input, 'requirements) t := ('input, 'requirements, 'value) t

  (** Applicative syntax. Prefer [let%map.Parameters ... and ...]
      with [ppx_let]; use [let+] and [and+] where the PPX is unavailable. *)
  module Let_syntax : sig
    (** Lift a value without declaring a runtime parameter slot. *)
    val return : 'value -> ('input, 'requirements, 'value) t

    (** Applicative infix operators for combining parameter declarations. *)
    include
      Applicative.Applicative_infix3
      with type ('value, 'input, 'requirements) t := ('input, 'requirements, 'value) t

    (** Map over declared SQL values without adding parameter slots. *)
    val ( let+ )
      :  ('input, 'requirements, 'value) t
      -> ('value -> 'result)
      -> ('input, 'requirements, 'result) t

    (** Combine declarations from left to right, retaining shared slot identities. *)
    val ( and+ )
      :  ('input, 'requirements, 'left) t
      -> ('input, 'requirements, 'right) t
      -> ('input, 'requirements, 'left * 'right) t

    (** Operations used by [ppx_let] for applicative composition. *)
    module Let_syntax : sig
      (** Lift a value without declaring a runtime parameter slot. *)
      val return : 'value -> ('input, 'requirements, 'value) t

      (** Expose declared SQL values to [f], retaining their parameter slots. *)
      val map
        :  ('input, 'requirements, 'value) t
        -> f:('value -> 'result)
        -> ('input, 'requirements, 'result) t

      (** Combine declarations and return their SQL values as a pair. *)
      val both
        :  ('input, 'requirements, 'left) t
        -> ('input, 'requirements, 'right) t
        -> ('input, 'requirements, 'left * 'right) t

      (** Map over declared SQL values without adding parameter slots. *)
      val ( let+ )
        :  ('input, 'requirements, 'value) t
        -> ('value -> 'result)
        -> ('input, 'requirements, 'result) t

      (** Combine declarations from left to right, retaining shared slot identities. *)
      val ( and+ )
        :  ('input, 'requirements, 'left) t
        -> ('input, 'requirements, 'right) t
        -> ('input, 'requirements, 'left * 'right) t

      (** Empty namespace required by the [ppx_let] expansion protocol. *)
      module Open_on_rhs : sig end
    end
  end
end

(** A reusable query or command accepting one typed input. [with_parameters]
    compiles static statements at definition time; [Dynamic] builds and
    compiles from input on each execution. *)
module Statement : sig
  (** A reusable statement from ['input] to ['output]. ['supports] records the
      dialects for which plans can be compiled. Query output
      shape includes the chosen execution cardinality; command output is
      [Affected_rows.t]. *)
  type ('input, 'output, 'supports) t =
    ('input, 'output, 'supports) Typed_sql_private.Statement.t

  (** A static statement definition that failed compilation for one dialect. *)
  type definition_error =
    { dialect : Dialect.t (** Dialect whose compilation failed. *)
    ; error : Compile_error.t (** Structural compilation error. *)
    }
  [@@deriving sexp_of]

  (** Raised when a static statement cannot be compiled. *)
  exception Definition_error of definition_error

  (** Structured reason why a runtime parameter could not be bound. *)
  type binding_error_message =
    | Unknown_parameter_slot
    (** A bound expression refers to a slot outside the statement's parameter
        scope. *)
    | Negative_pagination_value of int
    (** A pagination getter returned a negative value. *)
  [@@deriving sexp_of]

  (** A runtime input that could not be converted into bind parameters. *)
  type binding_error =
    { name : string option (** Optional name assigned when declaring the slot. *)
    ; message : binding_error_message (** Structured reason for the failure. *)
    }
  [@@deriving sexp_of]

  (** Failures produced while resolving or rendering a statement for one
      concrete input and dialect. *)
  type sql_error =
    | Unsupported_dialect of Dialect.t
    (** The statement has no precompiled plan for the requested dialect. *)
    | Dynamic_input_required
    (** The statement is dynamic or selects a branch from input, so its SQL
        shape cannot be chosen without [input]. *)
    | Invalid_parameter of binding_error
    (** A runtime parameter failed validation before execution. *)
    | Compilation_error of definition_error
    (** Building a dynamic statement for the supplied input failed. *)
  [@@deriving sexp_of]

  (** A diagnostic representation of a bound value. [Encoded] is not a SQL
      literal and must not be substituted into the SQL template. *)
  type parameter_value =
    | Null (** An encoded SQL NULL, distinct from an unbound diagnostic value. *)
    | Encoded of string
    (** Codec output for diagnostics, not an executable SQL literal. *)
  [@@deriving sexp_of]

  (** One distinct placeholder in SQL order. [dialect_type] is the PostgreSQL
      SQL type, or the SQLite storage class when a value has been bound. *)
  type parameter =
    { position : int (** One-based bind position in rendered SQL. *)
    ; placeholder : string (** Dialect placeholder, such as [$1] or [?1]. *)
    ; name : string option (** Optional diagnostic name assigned by the declaration. *)
    ; db_type : string (** Backend-independent codec description. *)
    ; dialect_type : string option
      (** Resolved native SQL type or bound SQLite storage class, if known. *)
    ; value : parameter_value option
      (** Encoded diagnostic value, absent when no input was bound. *)
    }
  [@@deriving sexp_of]

  (** One SQL result column. [name] is present for a direct column reference
      or a declared raw output field; computed DSL expressions have no source name. SQLite
      result storage classes depend on runtime values, so [dialect_type] is
      provided only for PostgreSQL. *)
  type output_column =
    { position : int (** One-based position in the SQL output list. *)
    ; name : string option (** Direct source-column or raw-output name, if available. *)
    ; db_type : string (** Backend-independent result codec description. *)
    ; dialect_type : string option
      (** PostgreSQL native output type; absent for SQLite. *)
    }
  [@@deriving sexp_of]

  (** Cardinality of the statement result. [One] and [Optional] include
      statements whose cardinality is checked at execution time. *)
  type row_cardinality =
    [ `Many (** Decode any number of rows into a list. *)
    | `One (** Require exactly one row at execution. *)
    | `Optional (** Require zero or one row at execution. *)
    ]
  [@@deriving sexp_of]

  (** The resolved output contract: ordered query columns and execution
      cardinality, or an affected-row command result. *)
  type output =
    | Query_output of
        { cardinality : row_cardinality (** Cardinality selected for execution. *)
        ; columns : output_column list (** SQL output columns in decoder order. *)
        } (** Returned column layout and required execution cardinality. *)
    | Command_output
    (** No returned columns; execution produces an affected-row result. *)
  [@@deriving sexp_of]

  (** Whether a statement returns decoded rows or only an affected-row result. *)
  type statement_kind =
    [ `Query (** Return decoded rows with the declared execution cardinality. *)
    | `Command (** Return an affected-row result without decoded rows. *)
    ]
  [@@deriving sexp_of]

  (** Whether an AST is compiled at definition time or built and compiled
      from input during resolution. *)
  type statement_mode =
    [ `Static (** Reuse the AST compiled when the statement was defined. *)
    | `Dynamic (** Construct and compile an AST for each runtime input. *)
    ]
  [@@deriving sexp_of]

  (** Structural statement choices. [selected] is [None] inside a branch that
      was not visited. Unselected dynamic builders and input predicates are
      never evaluated for diagnostics. *)
  type statement_tree =
    | Leaf of
        { kind : statement_kind
          (** Whether this leaf returns rows or an affected-row result. *)
        ; mode : statement_mode (** Static or input-dependent AST construction. *)
        } (** A statement definition with no further structural choice. *)
    | Input_choice of
        { selected : bool option
          (** Selected input branch, or [None] when the branch was not visited. *)
        ; if_true : statement_tree
          (** Structure of the true branch, even when not selected. *)
        ; if_false : statement_tree
          (** Structure of the false branch, even when not selected. *)
        } (** Alternative statement branches selected by a runtime input predicate. *)
    | Dialect_choice of
        { selected : Dialect.t option
          (** Selected dialect, or [None] in an unvisited branch. *)
        ; postgresql : statement_tree (** Structure of the PostgreSQL branch. *)
        ; sqlite : statement_tree (** Structure of the SQLite branch. *)
        } (** Alternative statement branches selected by the connection dialect. *)
  [@@deriving sexp_of]

  (** Diagnostics for the selected execution branch and dialect. Parameter
      values are present only when inspection has bound an input. *)
  type inspection =
    { dialect : Dialect.t (** Dialect selected for this inspection. *)
    ; parameters : parameter list (** Distinct bind slots in SQL order. *)
    ; output : output (** Resolved result layout and execution cardinality. *)
    ; tree : statement_tree
      (** Branch structure with choices marked only where evaluated. *)
    }
  [@@deriving sexp_of]

  (** Statement-resolution failures or a mapped codec failure encountered
      while encoding a diagnostic parameter value. *)
  type inspection_error =
    | Statement_error of sql_error
    (** Statement resolution failed before diagnostic encoding. *)
    | Codec_error of
        { position : int (** One-based position of the parameter that failed encoding. *)
        ; name : string option (** Optional diagnostic name of the failed parameter. *)
        ; message : string (** Codec-provided explanation of the encoding failure. *)
        } (** A bound parameter could not be encoded for diagnostic inspection. *)
  [@@deriving sexp_of]

  (** A failure while producing copyable diagnostic SQL. [Resolution_failure]
      retains statement and codec errors; [Unrepresentable_literal] identifies
      a bound value that cannot be written with the same SQL meaning. *)
  type debug_sql_error =
    | Resolution_failure of inspection_error
    (** Inspection failed before literal rendering could finish. *)
    | Unrepresentable_literal of
        { position : int (** One-based bind position without an equivalent literal. *)
        ; name : string option (** Optional diagnostic name of the parameter. *)
        ; reason : string (** Why rendering a literal would lose SQL meaning. *)
        } (** A bound value cannot be rendered as an equivalent SQL literal. *)
  [@@deriving sexp_of]

  (** Raised by [sql_exn] for SQL rendering failures other than compilation. *)
  exception Sql_error of sql_error

  (** Raised by [inspect_exn] when a mapped parameter codec cannot produce its
      diagnostic value. Statement errors use [Sql_error], and dynamic
      compilation failures use [Definition_error]. *)
  exception Inspection_error of inspection_error

  (** Raised by [debug_sql_exn]. *)
  exception Debug_sql_error of debug_sql_error

  (** Parameter declarations and statement builders for one input type. The
      declarations share bind slots; combine declaration results
      applicatively before using their values in SQL. *)
  type ('input, 'requirements, 'supports) parameters = private
    { expr :
        'value.
        ?name:string
        -> 'value Db_type.t
        -> get:('input -> 'value)
        -> ('input, 'requirements, ('value, 'requirements) Expr.t) Parameters.t
      (** Declare a typed bind slot read from ['input]. Reusing the expression
          inside the mapping operation reuses this slot and its parameter
          index. *)
    ; optional_expr :
        'value.
        ?name:string
        -> 'value Db_type.t
        -> get:('input -> 'value option)
        -> ( 'input
             , 'requirements
             , ('value, 'requirements) Optional_parameter.t )
             Parameters.t
      (** Declare one nullable bind slot with nullable and non-null views.
          Both views refer to the same SQL parameter. *)
    ; column :
        'row 'base 'value.
        ?name:string
        -> ('row, 'base, 'value) Column.t
        -> get:('input -> 'value)
        -> ('input, 'requirements, ('value, 'requirements) Expr.t) Parameters.t
      (** Declare a bind slot using a column's database type. Reusing the
          expression inside the mapping operation reuses this slot and its
          parameter index. Its diagnostic name defaults to the column name;
          [name] overrides it. *)
    ; non_negative_int :
        name:string
        -> get:('input -> int)
        -> ('input, 'requirements, 'requirements Pagination_parameter.t) Parameters.t
      (** Declare a pagination slot. Binding fails before execution when the
          getter returns a negative integer. *)
    ; non_negative_int_opt :
        name:string
        -> get:('input -> int option)
        -> ( 'input
             , 'requirements
             , 'requirements Pagination_parameter.optional )
             Parameters.t
      (** Declare an optional pagination slot. [None] is bound as SQL [NULL];
          [Some n] must be non-negative. Only PostgreSQL query builders accept
          this slot. *)
    ; query_many :
        'row 'kind 'cardinality.
        ('row, 'kind, 'cardinality, 'requirements) Result_query.t
        -> ('input, 'row list, 'supports) t
      (** Compile a query with the parameters declared so far. Its runtime
          input type is ['input]. Raises [Definition_error] if compilation
          fails for any dialect selected by the witness. *)
    ; query_one :
        'row 'kind 'cardinality.
        ('row, 'kind, ([> `Exactly_one ] as 'cardinality), 'requirements) Result_query.t
        -> ('input, 'row, 'supports) t
      (** Compile a query with a static exactly-one proof. Raises
          [Definition_error] if compilation fails for any selected dialect. *)
    ; query_optional :
        'row 'kind 'cardinality.
        ('row, 'kind, ([> `At_most_one ] as 'cardinality), 'requirements) Result_query.t
        -> ('input, 'row option, 'supports) t
      (** Compile a query with a static at-most-one proof. Raises
          [Definition_error] if compilation fails for any selected dialect. *)
    ; expect_one :
        'row 'kind 'cardinality.
        ('row, 'kind, 'cardinality, 'requirements) Result_query.t
        -> ('input, 'row, 'supports) t
      (** Compile a query with an execution-time exactly-one check. Raises
          [Definition_error] if compilation fails for any selected dialect. *)
    ; expect_optional :
        'row 'kind 'cardinality.
        ('row, 'kind, 'cardinality, 'requirements) Result_query.t
        -> ('input, 'row option, 'supports) t
      (** Compile a query with an execution-time at-most-one check. Raises
          [Definition_error] if compilation fails for any selected dialect. *)
    ; command : 'requirements Command.t -> ('input, Affected_rows.t, 'supports) t
      (** Compile a command. Raises [Definition_error] if compilation fails for
          any selected dialect. *)
    }

  (** Build static statements with shared parameter declarations. Combine
      declarations with [Parameters.Let_syntax] before using their values in a
      query. The callback returns an applicative value containing compiled
      statements; each compilation captures the declarations made so far. Use
      [Dialect.portable] to compile for PostgreSQL and SQLite. *)
  val with_parameters
    :  dialect:('requirements, 'supports) Dialect.supports
    -> (params:('input, 'requirements, 'supports) parameters
        -> ('input, 'requirements, 'a) Parameters.t)
    -> 'a

  (** Compile a query without runtime parameters. The statement accepts [unit]
      as input. Compilation failures raise [Definition_error]. *)
  val query_many
    :  dialect:('requirements, 'supports) Dialect.supports
    -> ('row, 'kind, 'cardinality, 'requirements) Result_query.t
    -> (unit, 'row list, 'supports) t

  (** Compile a query with a static exactly-one proof and no runtime
      parameters. The statement accepts [unit] as input. *)
  val query_one
    :  dialect:('requirements, 'supports) Dialect.supports
    -> ('row, 'kind, [> `Exactly_one ], 'requirements) Result_query.t
    -> (unit, 'row, 'supports) t

  (** Compile a query with a static at-most-one proof and no runtime
      parameters. The statement accepts [unit] as input. *)
  val query_optional
    :  dialect:('requirements, 'supports) Dialect.supports
    -> ('row, 'kind, [> `At_most_one ], 'requirements) Result_query.t
    -> (unit, 'row option, 'supports) t

  (** Compile a query without runtime parameters and require exactly one row at
      execution time. The statement accepts [unit] as input. *)
  val expect_one
    :  dialect:('requirements, 'supports) Dialect.supports
    -> ('row, 'kind, 'cardinality, 'requirements) Result_query.t
    -> (unit, 'row, 'supports) t

  (** Compile a query without runtime parameters and require at most one row at
      execution time. The statement accepts [unit] as input. *)
  val expect_optional
    :  dialect:('requirements, 'supports) Dialect.supports
    -> ('row, 'kind, 'cardinality, 'requirements) Result_query.t
    -> (unit, 'row option, 'supports) t

  (** Compile a command without runtime parameters. The statement accepts
      [unit] as input. *)
  val command
    :  dialect:('requirements, 'supports) Dialect.supports
    -> 'requirements Command.t
    -> (unit, Affected_rows.t, 'supports) t

  (** Statements whose SQL shape depends on the runtime input. The witness
      restricts compilation to one concrete dialect or to both portable
      dialects. Constructors
      retain a pure callback without invoking it or compiling a plan. Each
      [sql] or adapter [run] invokes it once and compiles for the selected
      supported dialect, without caching. Values supplied to the DSL remain
      bound parameters of that invocation, including values passed through
      [Expr.constant]. Compilation failures are returned at execution time;
      exceptions raised by the callback propagate unchanged. Result
      cardinality is checked by the adapter. *)
  module Dynamic : sig
    (** Build a query from each runtime input and return every row. *)
    val query_many
      :  dialect:('requirements, 'supports) Dialect.supports
      -> ('input -> ('row, 'kind, 'cardinality, 'requirements) Result_query.t)
      -> ('input, 'row list, 'supports) t

    (** Build a query with a static exactly-one proof from each runtime input. *)
    val query_one
      :  dialect:('requirements, 'supports) Dialect.supports
      -> ('input -> ('row, 'kind, [> `Exactly_one ], 'requirements) Result_query.t)
      -> ('input, 'row, 'supports) t

    (** Build a query with a static at-most-one proof from each runtime input. *)
    val query_optional
      :  dialect:('requirements, 'supports) Dialect.supports
      -> ('input -> ('row, 'kind, [> `At_most_one ], 'requirements) Result_query.t)
      -> ('input, 'row option, 'supports) t

    (** Build a query from each runtime input and require exactly one row at
        execution time. *)
    val expect_one
      :  dialect:('requirements, 'supports) Dialect.supports
      -> ('input -> ('row, 'kind, 'cardinality, 'requirements) Result_query.t)
      -> ('input, 'row, 'supports) t

    (** Build a query from each runtime input and require at most one row at
        execution time. *)
    val expect_optional
      :  dialect:('requirements, 'supports) Dialect.supports
      -> ('input -> ('row, 'kind, 'cardinality, 'requirements) Result_query.t)
      -> ('input, 'row option, 'supports) t

    (** Build a command from each runtime input. *)
    val command
      :  dialect:('requirements, 'supports) Dialect.supports
      -> ('input -> 'requirements Command.t)
      -> ('input, Affected_rows.t, 'supports) t
  end

  (** Select between two statement branches for the current
      input. Calls can be nested when more than two finite variants are
      required. Only the selected branch is resolved; dynamic branches are
      supported. *)
  val choose
    :  when_:('input -> bool)
    -> if_true:('input, 'output, 'supports) t
    -> if_false:('input, 'output, 'supports) t
    -> ('input, 'output, 'supports) t

  (** Select the PostgreSQL or SQLite statement from the dialect used to
      resolve it. Both branches must have the same input and output types; the
      result supports both dialects. *)
  val choose_dialect
    :  postgresql:('input, 'output, [ `Postgresql ]) t
    -> sqlite:('input, 'output, [ `Sqlite ]) t
    -> ('input, 'output, Dialect.both) t

  (** Render a statement using a concrete dialect supported by its compiled
      plans. For a static statement, [input] may be omitted:
      the SQL template is read from the precompiled dialect plan without
      evaluating parameter getters. Dynamic statements and [choose] require
      [input] because it determines the SQL shape. [choose_dialect] selects by
      dialect and requires [input] only if its selected branch needs it. When
      supplied, [input] is also used to validate static parameter bindings. *)
  val sql
    :  dialect:'supports sql_dialect
    -> ?input:'input
    -> ('input, 'output, 'supports) t
    -> (string, sql_error) Result.t

  (** Render for a supported concrete dialect, raising [Sql_error] for input
      and parameter errors. Dynamic compilation failures raise [Definition_error]. *)
  val sql_exn
    :  dialect:'supports sql_dialect
    -> ?input:'input
    -> ('input, 'output, 'supports) t
    -> string

  (** Return SQL and diagnostics separately, without inserting values into SQL.
      Diagnostics describe the selected plan's output, shape and statement
      choices. Without [input], static statements expose parameter types and
      names, plus encoded values for constants, including literal pagination;
      input parameters have no value and their getters are not evaluated.
      Dynamic statements and input-selected branches require [input]. With
      [input], getters run once and all parameter values are encoded. Mapped
      codecs run for known values even without [input]; encoding failures
      return [Codec_error]. [params.column] uses the column name unless [name]
      was supplied. *)
  val inspect
    :  dialect:'supports sql_dialect
    -> ?input:'input
    -> ('input, 'output, 'supports) t
    -> (string * inspection, inspection_error) Result.t

  (** Like [inspect], raising [Sql_error] for statement errors,
      [Definition_error] for dynamic compilation failures, and
      [Inspection_error] for codec failures. *)
  val inspect_exn
    :  dialect:'supports sql_dialect
    -> ?input:'input
    -> ('input, 'output, 'supports) t
    -> string * inspection

  (** Produce a semicolon-terminated SQL statement with the given [input]
      rendered as dialect literals, ready to paste into psql or SQLite. This
      exposes parameter values and is for development diagnostics only;
      execution adapters continue to bind values separately. The selected
      dynamic or input branch is resolved once. A final line that may contain
      a SQL line comment is followed by a newline before the terminator. *)
  val debug_sql
    :  dialect:'supports sql_dialect
    -> input:'input
    -> ('input, 'output, 'supports) t
    -> (string, debug_sql_error) Result.t

  (** Like [debug_sql], raising [Debug_sql_error] on failure. *)
  val debug_sql_exn
    :  dialect:'supports sql_dialect
    -> input:'input
    -> ('input, 'output, 'supports) t
    -> string
end
