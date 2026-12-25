# Выбор колонки и точные границы времени

## Один обработчик для разных таблиц

В белом списке внешнему имени соответствует заранее построенная колонка.
`Column.pack` скрывает тип значения, сохраняя тип строки таблицы.
`Column_filter.predicate` разбирает ввод до построения запроса и возвращает
функцию для `Query.where`. Имена в списке должны быть уникальны, при повторе
выбирается первое совпадение.

```ocaml
open! Base
open Typed_sql

let filtered ~table ~project ~fields ~field ~op ~value =
  let open Result.Let_syntax in
  let%map predicate = Column_filter.predicate ~fields ~field ~op ~value in
  Query.(from table |> where predicate |> select project)
;;

module Samples = Epoch_schema.Time_samples

let samples =
  filtered
    ~table:Samples.table
    ~project:Samples.projection
    ~fields:
      [ "moment", Column.pack Samples.instant_column
      ; "local", Column.pack Samples.wall_column
      ]
    ~field:"local"
    ~op:">="
    ~value:(Some "1969-12-31 23:59:59.999999")
;;
```

`field` сравнивается с ключами списка с учётом регистра. В SQL попадает имя
из дескриптора. Операторы `=`, `<>`, `<`, `<=`, `>`, `>=` принимают
`Some text`. Для `bool` разрешены только `=` и `<>`. У nullable-колонки
`IS NULL` и `IS NOT NULL` принимают `None` и не создают параметров.
Строка `"NULL"` остаётся обычным входным значением. Ошибки имеют варианты
`Unknown_field`, `Invalid_operator`, `Invalid_value` и `Unsupported_type`.

Формат значения задаёт `Db_type.Postgresql.decode_text`. Для скалярного
`Db_type.map` используется его собственный decoder, при связывании параметров
вызывается его encoder. Порядок задаётся SQL-типом. Массивы, байты, вложенный
`option` и произвольные именованные типы требуют отдельного обработчика.
Для timestamp применяются ISO-строки, даже если в OCaml выбран `int64`.
У момента обязательно смещение или `Z`, у календарного значения суффикс зоны
запрещён. Ограничения диалекта проверяются при компиляции запроса.

Собственный обработчик может сопоставить упакованную колонку с
`Column.Required c` или `Column.Nullable c`. В обеих ветвях
`Db_type.Postgresql.decode_text (Column.base_db_type c) text` даёт значение
базового типа. Для сравнения через `Expr.column row c =$ ...` в первой ветви
подходит само значение, во второй — `Some value`. `Column.db_type c` уже
учитывает nullable. `Db_type.name` предназначен только для диагностики.

## Правила генератора

По умолчанию `timestamp with time zone` читается как абсолютный момент
`Ptime.t`, а `timestamp without time zone` как `Local_timestamp.t`.
Следующие [правила](../test/schema/epoch_rules.json) выбирают микросекунды
Unix в `int64` для моментов и только для одной календарной колонки, значение
которой приложение договорилось трактовать как UTC.

```json
{
  "version": 1,
  "rules": [
    { "priority": 0, "sql_type": "timestamp with time zone", "column": null, "module": "Typed_sql.Epoch.Timestamptz" },
    { "priority": 0, "sql_type": "timestamp without time zone", "column": "public[.]time_samples[.]wall", "module": "Typed_sql.Epoch.Local_utc" }
  ]
}
```

```sh
typed-sql-codegen --type-rules test/schema/epoch_rules.json \
  test/schema/epoch_schema.json > epoch_schema.ml
```

Генератор отклоняет несовместимый физический тип для этих двух модулей.
Значения записи и аргументы сравнения имеют типы `int64` и `int64 option`.
Операторы с суффиксом `$` берут кодек из левой части.
`Expr.constant Db_type.int64` создал бы параметр SQL-типа `bigint`.

```ocaml
open Infix

let query =
  Query.(
    from Samples.table
    |> where (fun row -> Samples.instant row >=$ -1L &&. (Samples.wall row <$ Some 1L))
    |> select Samples.projection)
;;
```

[Тест генерации](../test/schema/epoch_schema_test.ml) компилирует модуль
и проверяет вывод `Statement.inspect_exn`.

```sql
SELECT
  t0."instant",
  t0."wall"
FROM "public"."time_samples" AS t0
WHERE
  (
    (t0."instant" >= $1)
    AND (t0."wall" < CAST($2 AS "pg_catalog"."timestamp"))
  )
```

`$1` передаётся как `timestamp with time zone` со значением
`1969-12-31T23:59:59.999999-00:00`, `$2` как календарное
`1970-01-01 00:00:00.000001`. Смещение процесса и часовой пояс сессии
не участвуют в переводе календарной даты в epoch.

## Точный момент и целая миллисекунда

`Epoch.of_microseconds` и `Epoch.to_microseconds` связывают `int64` с
`Ptime.t`. Для календарной даты используйте `Epoch.local_utc_of_microseconds`
и `Epoch.microseconds_of_local_utc` только при договорённости об UTC.
Диапазон UTC от `0001-01-01` до конца `9999-12-31`.
`Epoch.microseconds_of_milliseconds` проверяет умножение на 1000.
`Epoch.milliseconds_of_microseconds` возвращает ошибку при ненулевом остатке.

Входные `0L` мс задают точный момент `0L` мкс. Условие `<= 0` исключает
`1L` мкс. Для отбора всей миллисекунды нужен интервал `[0, 1000)` мкс.
При `first = last = -1L` получается `[-1000, 0)`. Остаток исходного момента
по целым миллисекундам восстановить нельзя.

```ocaml
let through_instant ms =
  let open Result.Let_syntax in
  let%map us = Epoch.microseconds_of_milliseconds ms in
  Query.(
    from Samples.table
    |> where (fun r -> Samples.instant r <=$ us)
    |> select Samples.projection)
;;

let whole_milliseconds ~first ~last =
  let open Result.Let_syntax in
  let%map start, stop = Epoch.millisecond_range ~first ~last in
  Query.(
    from Samples.table
    |> where (fun r -> Samples.instant r >=$ start &&. (Samples.instant r <$ stop))
    |> select Samples.projection)
;;
```

`millisecond_range` проверяет порядок, сложение единицы с последней
миллисекундой, умножение и представимость обеих границ. При сравнении
с точным моментом проверку диапазона выполняет кодек параметра.

## Миграция

Если раньше сравнение принимало `Ptime.t`, после выбора правила используйте
`let%map us = Epoch.to_microseconds instant in ...` внутри
`Result.Let_syntax` и передайте `us` в `Samples.instant row >=$ us`.
Для nullable календарной колонки аналогично передавайте `Some us` после
`Epoch.microseconds_of_local_utc`. Без изменения правил типы остаются прежними.

PG’OCaml теперь передаёт микросекунды и для обычного `Db_type.timestamp`.
Дробные микросекунды и год 0000 при записи возвращают ошибку. Драйвер SQLite
в Caqti записывает только три дробных знака, поэтому адаптер отклоняет остаток
меньше миллисекунды. Если приложение разрешает усечение вниз, выберите
точность явно до привязки параметра, например `Ptime.truncate ~frac_s:6 t`
для PostgreSQL или `Ptime.truncate ~frac_s:3 t` для SQLite. Для точных значений
в PostgreSQL используйте колонки с точностью 6. Меньшая точность колонки
может привести к округлению самим сервером.
