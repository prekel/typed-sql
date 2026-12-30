# Компилятор и API материализации

Приложение к [ADR 0006](adr/0006-incremental-view-maintenance.md).
Раздел об исходниках фиксирует существующее поведение. Остальное — проект
границ и контрактов для обсуждения. [Примеры SELECT](ivm_examples.md)
остаются на текущем API.

## Где есть нужная информация

| Место в текущем коде | Что доступно и где проходит граница |
| --- | --- |
| [`Table.t`](../lib/table.ml#L3), [`Column.t`, `pack` и `source_id_for`](../lib/column.ml#L7), [`Table_ref.create`](../lib/table_ref.ml#L10) | Физическое имя, схема, владелец, базовый тип и nullable descriptor. Каждая ссылка получает свежий номер. Номер различает роли self join, не идентифицирует таблицу между процессами. Phantom row не является значением строки |
| [`Query.from`](../lib/query.ml#L16), [`inner_join`, `left_join`](../lib/query.ml#L173), [`where` и `group_by`](../lib/query.ml#L438) | Builder хранит контекст ссылок и `Ast.select`. Callback уже вычислен при построении. JOIN добавляется последовательно, на правой стороне LEFT после ON появляется nullable reference |
| [`Expr.column`, `nullable_column`, `to_nullable` и `constant`](../lib/expr.ml#L3), [`Condition`](../lib/condition.ml#L3), [`Ast.expr` и `condition`](../lib/ast.ml#L40) | Есть дерево SQL, у колонки есть source id, имя и упакованный descriptor. Не каждый узел аннотирован типом. `to_nullable` меняет descriptor без изменения node. Условие не исполняется на OCaml-строках |
| [`Query.select`](../lib/query.ml#L330), [`Result_query.t`](../lib/result_query.ml#L6), [`Projection.t` и `types`](../lib/projection.ml#L3), [`Projection.Make.run_t`](../lib/projection.ml#L273) | В SELECT попадает плоская последовательность выражений. Отдельно остаются типизированные Field, Both, Pure и Map, а также требование exactly-one. `map` может поменять порядок, забыть оба поля или вернуть функцию. Кортеж на выходе декодера не доказывает структуру SQL |
| [`Derived_table.create` и `create_inferred`](../lib/derived_table.ml#L95), [`Fields`](../lib/derived_table.ml#L8), [`Validator.validate_output_schema`](../lib/validator.ml#L1254) | Явная relation связывает выходные позиции с descriptor колонок. Проверяются прямые имена, дубликаты и векторы типов. Fields хранит дерево Expr/Both без map. Переименование не доказывает происхождение и уникальность |
| [`Cte.select`, `recursive` и `with_result`](../lib/cte.ml#L39), [`Query.not_exists`](../lib/query.ml#L425), [`Ast.select_query` и `compound`](../lib/ast.ml#L188) | Есть локальные определения, ссылки по id, вложенные запросы, внешние ссылки, ветви set operations и сырые фрагменты. Обходить надо и условия, и проекции, и тела CTE. [`Postgresql.Cte.returning`](../lib/typed_sql.mli#L2848) показывает, почему маркер SELECT не гарантирует чистоту |
| [`Insert.ast`](../lib/insert.ml#L153), [`Update.ast`](../lib/update.ml#L106), [`Delete.ast`](../lib/delete.ml#L35), [`Merge.returning`](../lib/merge.ml#L164), [`Command.t`](../lib/command.ml#L3) | До финализации известны тип таблицы и scope. Команда хранит цель, input, назначения и фильтр в AST, но публичный `Command.t` сохраняет только requirements. [`Ast.returning`](../lib/ast.ml#L323) — одна проекция над командой, отдельных образов OLD и NEW нет |
| [`Normalizer.normalize_condition`, `normalize_select`](../lib/normalizer.ml#L67), [`Validator.validate_joins`](../lib/validator.ml#L288), [`validate_select_with`](../lib/validator.ml#L746), [`validate_select_query_full`](../lib/validator.ml#L1356) | Нормализация упрощает логические выражения. Валидатор проверяет видимость, SQL-типы, агрегаты и вложенные формы. Он не получает каталог ограничений и не выдаёт доказательство ключа. Анализировать следует нормализованную семантику полного запроса |
| [`Compiler.compile_query_plan` и `compile_command_plan`](../lib/compiler.ml#L63), [`Lower.result_query`](../lib/lower.ml#L620), [`Renderer.aliases_for_select` и `render_parameter`](../lib/renderer.ml#L83) | После проверки проекции и cardinality `Lower` ещё использует типы AST, но применяет правила диалекта. Renderer назначает aliases и позиции параметров. В плане остаются template, параметры, стёртая по requirements проекция и shape. Дерево FROM/WHERE утрачено |
| [`Statement.compile_with_witness`](../lib/statement.ml#L349), [`with_parameters`, `choose` и `Dynamic`](../lib/statement.ml#L469), [`resolve_details`](../lib/statement.ml#L579), [`inspection`](../lib/typed_sql.mli#L3350) | Статические ветви компилируются при определении. Slot получает значение при выполнении. Dynamic хранит функцию построения по input. Inspection описывает выбор, параметры и выход, не раскрывает реляционные зависимости |
| [`Typed_sql_backend.Statement.resolve`](../backend/typed_sql_backend.mli#L222), [`Compiled_query.t`](../lib/compiled_query.ml#L5), [Caqti `run`](../caqti-lwt/typed_sql_caqti_lwt.ml#L955), [PG’OCaml `run_with_cache`](../pgocaml-lwt/typed_sql_pgocaml_lwt.ml#L558) | На границе исполнения нужны значения параметров, template, cardinality и decoder. Из SQL-текста и shape нельзя однозначно восстановить типизированные роли или связь с getters |
| [`Schema_ir.column`, `foreign_key`, `unique_constraint`, `table`](../schema/schema_ir.ml#L49), [аксессоры и snapshot](../schema/typed_sql_schema.mli#L143), [`Schema_codegen.generate_table`](../schema/schema_codegen.ml#L573) | Отдельный каталог хранит позиции PK, nullable, generated, типы, FK, UNIQUE и часть сведений PostgreSQL. Генератор выпускает `row`, record `t`, колонки, метаданные и projection. Список FK не даёт действий ON DELETE, достоверности и времени проверки всех ограничений. Из snapshot нельзя вывести отсутствие триггеров или RLS |

Дополнительные ориентиры — [архитектура](architecture.md),
[статический ввод](statement_inputs.md), [динамические statements](dynamic_statements.md),
[снимки схемы](schema_snapshot.md) и [ограничения кеша PPX](ppx_roadmap.md).
[ADR 0005](adr/0005-cache-only-ppx.md) исключает расчёт на собственный
SQL parser как источник lineage. [ADR 0003](adr/0003-constraint-errors.md)
описывает эксперимент с более богатым каталогом. Приписывать его свойства
текущему `Schema_ir` нельзя.

## Выбор точки расширения

| Вариант | Выгода | Цена и граница применимости |
| --- | --- | --- |
| Прямое переписывание semantic AST | Все ссылки и подзапросы видны, можно строить предикат на конкретной роли | Нужны свежие id при копировании, корректные scopes, сохранение слотов, nullable и проекции. Для анализа малого SELECT достаточно чтения |
| Свой relational IR после validation | Отдельные Scan, Join, Filter, Project с явной схемой выхода удобны для доказательств, нескольких интерпретаторов и оптимизаций | Второй lowering, проверка и обратная трансляция. Оправдан при D или многократном использовании одних правил, избыточен для внешнего среза |
| Ещё один DSL поверх typed-sql | Можно одновременно собрать Q и свидетельства зависимостей без изменений ядра | Пользователь заново выражает старые запросы. Произвольный вложенный Expr остаётся непрозрачным. Принимать только закрытые конструкторы |
| Ограниченный класс обычных `Result_query.select` | Пользователь сохраняет запрос. Компилятор проверяет конкретный положительный фрагмент | Отказ при инициализации для части хорошо типизированных SELECT. Нужен небольшой доступ к анализу в ядре |
| Tagless-final, функтор по сигнатуре операций | Можно получить SQL и интерпретацию зависимостей из одной программы | Полиморфный авторский код и второй набор комбинаторов, трудно переиспользовать готовые значения. Очерёдность вызовов OCaml и произвольный map требуют ограничений. Возможен для независимого формального ядра |

Предлагается четвёртый вариант. Внутренний проверенный анализ — запись
с упорядоченными ролями, квалифицированными источниками, прочитанными
колонками, позициями прямых выходов, видом узла, константами допустимых
типов и причинами отказа с путём в дереве. Например,
`out[1] ← role(0).id`. Для первой версии достаточно распознать scan,
CROSS и конъюнкции сравнений полей с константами. Неизвестный узел нельзя
молча пропускать, включая условия, вложенные CTE и блокировки.

```mermaid
flowchart TD
  Q["Result_query или Command"] --> N["Normalizer"]
  N --> V["Validator и проверки плана"]
  V --> L["Lower"]
  L --> R["Renderer и Statement"]
  V --> S["Анализ по запросу расширения"]
  S --> K["Роли, поля, ключи и зависимости"]
  K --> P["Проверка стратегии и DAG"]
  P --> G["Новые запросы обычного DSL"]
  G --> N
```

Обычное исполнение не включает ветку S. Повторный проход сгенерированных
запросов не вызывает IVM рекурсивно.

1. В `typed-sql.private` выделить общий чистый шаг получения
   проверенного нормализованного дерева из начала `compile_query_plan`.
   Сохранить проверки типов projection и `requires_exactly_one`.
   Для команд аналогично использовать путь `compile_command_plan`.
   Не менять порядок ошибок или обычный renderer.
2. Собрать зависимости видимых ролей и lineage по позиции. Отдельно
   проверить форму декодера. Не восстанавливать nullable из одного
   `Ast.expr`. Запретить сырые узлы, часы, эффекты, блокировки, неизвестные
   codecs и свободные слоты. Позднее разрешать чистые конструкции
   по одной, анализируя все их дочерние ветви.
3. В расширении сопоставить схемы, вывести ключи и необходимые
   функциональные зависимости. Проверить прямую проекцию всех PK.
   Вести список предпосылок, которые нужно подтвердить при активации
   программы в БД. Отсутствие сведений о ключе не равно доказательству.
4. Выбрать K и A согласно политике. Собрать индекс зависимостей и DAG.
   Сначала строить `Derived_table.create` с колонками цели, затем
   `Query.from_derived` с внешним ограничением по этим колонкам.
   Повторное применение к старой M использует тот же descriptor.
   Списки ключей передаются через [`Db_type.Postgresql.array_list`](../lib/typed_sql.mli#L338),
   [`Postgresql.Expr.equals_any_list`](../lib/typed_sql.mli#L2876)
   и [`Statement.with_parameters`](../lib/typed_sql.mli#L3486).
   Обычный SQL-планировщик может протолкнуть предикат. Если требуется
   явный pushdown, начать с непересекающихся ветвей сканирования из
   [примера 1](ivm_examples.md), сохранив исходное выражение.
5. Построить команды для рабочей таблицы через [`Insert.from_select`](../lib/insert.ml#L102)
   и сравнение через [`Query.not_exists`](../lib/query.ml#L425) и
   [`Delete.where`](../lib/delete.ml#L23). Рабочие descriptors той же
   формы можно получить из имён и `Column.base_db_type` через
   [`Column.pack`](../lib/typed_sql.mli#L426), сохранив nullable.
   Нужны разные ссылки на разные вхождения. Валидировать и рендерить заново,
   не переносить готовые placeholders. Идентификаторы только через
   [`Identifier`](../lib/typed_sql.mli#L10), значения только через bind.
6. Позже при наличии нескольких стратегий выделять IR ровно для доказанного
   фрагмента. Каждый узел несёт схему, bag/set, ключи, lineage, требования
   порядка, чистоту, версию входов. Вывод дельт и выбор промежуточных
   материализаций выполняются до оптимизации. Проверять схемы, scope
   и кратности после преобразований и снова понижать в имеющийся AST.
   Не имеющий корректного отображения узел завершает этот путь отказом.

### Можно ли оставить AST закрытым

[`lib/dune`](../lib/dune#L13) создаёт отдельную библиотеку
`typed-sql.private`. [Реэкспорты](../lib/typed_sql.ml#L59) скрыты
[сигнатурой `Result_query`](../lib/typed_sql.mli#L1153). У внешнего
пакета нет равенства типов публичного и внутреннего `Result_query.t`,
даже если добавить зависимость на private. Напротив,
[`Statement.t`](../lib/typed_sql.mli#L3205) явно разделяет тип с private,
но на этой стадии слишком поздно.

Поэтому первое исследование можно провести на внутренних значениях
в отдельном тесте проекта. Для переноса на обычные запросы предложить
маленький `Typed_sql.Analysis`, реализованный внутри фасада. Он возвращает
только описанные выше факты или типизированную причину отказа. Для DML
аналогично возвращать физическую цель, вид операции, изменяемые колонки,
признаки конфликтов и вложенных эффектов. Выводить эти факты из проверенной
команды, а не доверять аргументу пользователя. Не экспортировать
`Result_query.ast`, `with_ast`, конструкторы или общий произвольный visitor.
Выходной формат анализа сам становится публичным контрактом. Если даже
такое расширение нежелательно, ограниченный отдельный DSL — честный
компромисс. Для A с явно доверенным Q или ручного эксперимента на публичном
API достаточно `Derived_table.create` и внешнего ограничения без анализа.

## Предлагаемые варианты API

### 1. Один SELECT, структурная цель и скомпилированный план

Эскиз сигнатуры чистого пакета. `schema` поступает извне, поэтому
компиляция не открывает соединений. Сужение requirements до
[`Dialect.postgresql`](../lib/typed_sql.mli#L2465) намеренное. Для
запросов с уже зафиксированным `Dialect.portable` может потребоваться
явное приведение по ковариантности либо отдельный вход со свидетелем.
Входной `'card` допускает разные доказательства cardinality.

```ocaml
open! Base
open Typed_sql

type error
type policy = Require_keys | Allow_full | Full_only
type strategy = Keys | Full
type explanation =
  { target : Identifier.t * Identifier.t
  ; sources : (Identifier.t * Identifier.t) list
  ; strategy : strategy
  ; reasons : string list
  ; indexes : string list
  }

module Fields : sig
  type ('table, 'row) t
  val column : ('t, 'base, 'a) Column.t -> ('t, 'a) t
  val both : ('t, 'a) t -> ('t, 'b) t -> ('t, 'a * 'b) t
end

module Key : sig
  type ('table, 'key) t
  val column : ('t, 'a, 'a) Column.t -> ('t, 'a) t
  val both : ('t, 'a) t -> ('t, 'b) t -> ('t, 'a * 'b) t
end

module View : sig
  type ('table, 'row, 'key) t
  type packed = Pack : ('t, 'r, 'k) t -> packed
  val define
    :  query:('r, Result_query.select, 'card, Dialect.postgresql) Result_query.t
    -> target:'t Table.t
    -> fields:('t, 'r) Fields.t
    -> key:('t, 'k) Key.t
    -> policy:policy
    -> (('t, 'r, 'k) t, error) Result.t
  val pack : ('t, 'r, 'k) t -> packed
end

module Program : sig
  type t
  val compile
    :  schema:Typed_sql_schema.Schema_ir.t
    -> View.packed list
    -> (t, error) Result.t
  val explain : t -> explanation list
end

type ('key, 'row) diff =
  { removed : ('key * 'row) list
  ; added : ('key * 'row) list
  }
```

Пример вызова дан в [ADR](adr/0006-incremental-view-maintenance.md).
`Fields` и `Key` можно реализовать двумя непустыми деревьями GADT.
Лист Fields экзистенциально скрывает base, сохраняя значение, лист Key
требует совпадения base и значения. Проход по дереву строит проекции
целевых колонок через `Projection.expr` и `Projection.both`, а также
непустой [`Insert.Columns`](../lib/typed_sql.mli#L2047). Пара образует
составной ключ без ограничений на число полей. `View.Pack` скрывает
локальные параметры, поэтому в программе соседствуют разные цели.

OCaml отвергнет ключ из nullable-колонки `('t,int64,int64 option)`,
ключ другой phantom-таблицы, `RETURNING` вместо SELECT и несовместимый тип
пары. Он не исключит `Column.v` с option-codec, два одинаковых поля,
совпадение phantom-типов у двух вручную объявленных таблиц, перестановку
двух bigint или `Projection.map` с результатом того же типа. При определении
проверять физического владельца, запрет NULL в ключе, отсутствие дубликатов,
вхождение ключа в fields, форму Field/Both и порядок выходов. Позиционное
соответствие одинаковых типов — ответственность автора, его следует показать
в explain. При строгой политике можно потребовать явное сопоставление
имён. При компиляции проверять lineage и уникальность по каталогу.
`Projection.return`, `map` и построенный через него record не принимаются
в этом варианте. Декодировать record можно при обычном чтении цели.

Важная деталь реализации — знание имени SQL-типа не уточняет тип OCaml
внутри `View.Pack`. Для MVP после проверки имён, порядка, NOT NULL и точного
встроенного типа `bigint` можно построить для каждой позиции **новый**
дескриптор через [`Column.v`](../lib/typed_sql.mli#L440) с проверенным
именем и `Db_type.int64`. Проецировать PK источника для захвата и строить
предикаты цели с этими дескрипторами. Тогда в каждой роли используется
`int64 list`, а SQL-компилятор снова проверяет векторы типов. Типизированный
diff читает исходная структура Fields/Key. Для расширения за пределы
bigint понадобятся отдельные типизированные ветви или свидетельства типов.

### 2. Явные изменения и подсказки

Следующий фрагмент продолжает сигнатуру. Вариант полезен для теста правил,
интеграции собственного журнала и явно доверенных источников.

```ocaml
module Source : sig
  type ('table, 'row) t
  val define : 't Table.t -> ('t, 'r) Fields.t -> (('t, 'r) t, error) Result.t
end

type 'r change =
  | Inserted of 'r
  | Updated of { before : 'r; after : 'r }
  | Deleted of 'r

type changes = Changes : ('t, 'r) Source.t * 'r change list -> changes

module Hint : sig
  type t
  val extra_keys
    :  ('s, 'a) Source.t
    -> ('v, 'r, 'k) View.t
    -> ('a change -> 'k list)
    -> t
  val analyze : Program.t -> hints:t list -> changes list -> (explanation list, error) Result.t
end
```

Например, для источника формы `int64 * int64 option` значение
`Changes (source, [ Updated { before = (7L, None); after = (8L, Some 9L) } ])`
сохраняет обе версии, включая SQL NULL. Подсказка
`Hint.extra_keys source view (fun _ -> [ 7L, 3L ])` подходит цели с
составным ключом int64 × int64. Функция выполняется над изменениями,
не попадает в AST. Списки объединяются с автоматически найденными ключами,
правило не может уменьшать доказанное множество. Для переопределения
стратегии без доверия к функции можно выбрать `Full_only`. Полная замена
вывода K пользовательской функцией остаётся вне гарантий MVP.

Внутри упакованного значения обходить изменение вместе с его собственным
Fields. Для общего журнала кодировать позиции типизированными bind через
этот же дескриптор, сопоставлять таблицы на уровне SQL. Одинаковое имя
не даёт OCaml-свидетельства равенства двух экзистенциальных типов.
В частности, для двух одинаковых кортежей OCaml не проверяет достоверность
происхождения данных. Поток изменений нельзя считать подтверждением DML
только из-за типа.

### 3. Контролируемые записи вместо ручной передачи old/new

Пример узкой границы для первого выпуска. В чистом пакете принять ещё
не завершённые builders, собрать `command` для анализа и `returning` для
исполнения из одного immutable значения, сохранить в `Write.t` закрытый
план и описание захвата. Базовый путь поддерживает unit input, что
позволяет начать с небольших пакетов. Статические планы обслуживания
не зависят от размера пакета.

```ocaml
module Write : sig
  type t
  val insert
    :  ('t, 'r) Source.t
    -> ('t, Dialect.postgresql) Insert.t
    -> (t, error) Result.t
  val update
    :  ('t, 'r) Source.t
    -> ('t, Update.scoped, Dialect.postgresql) Update.t
    -> (t, error) Result.t
  val delete
    :  ('t, 'r) Source.t
    -> ('t, Delete.scoped, Dialect.postgresql) Delete.t
    -> (t, error) Result.t
end

module type Runner = sig
  type connection
  type failure
  type report
  val apply
    :  conn:connection
    -> Program.t
    -> request_id:string
    -> Write.t list
    -> (report, failure) Result.t Lwt.t
  val apply_observing
    :  conn:connection
    -> Program.t
    -> request_id:string
    -> observe:('t, 'r, 'k) View.t
    -> Write.t list
    -> (('k, 'r) diff, failure) Result.t Lwt.t
end
```

`Runner` расположен **только в пакете исполнения**. `apply_observing` —
опция для малых ответов после MVP. Пример использования при уже определённых
`source_a`, `plan` и подключённом модуле `Runtime` выглядит так.

```ocaml
let add_active id =
  Write.insert source_a
    Insert.(
      into A.table
      |> values Assignment.[ value A.id_column id; value A.active_column true ])

let maintain conn request_id writes =
  Runtime.apply ~conn plan ~request_id writes
```

В примере `Write.insert` завершает builder сам, поэтому вызов `command`
в месте использования исключил бы доступ к типизированному `returning`.
Для статического параметризованного DML следующий шаг — построить
`Write` внутри области [`params.query_many`](../lib/statement.ml#L273)
и упаковать statement с соответствующим input при вызове.
Уже скомпилированный произвольный statement этот контракт не выполняет.

`apply_observing` проверяет членство и точную версию наблюдаемого определения
до DML. Можно держать SQL-разность в таблицах до конца пакета и читать
её проекцией ключа и полей из переданного типизированного `observe`.
Такой путь не требует извлекать тип из `View.packed`. При повторном
`request_id` вернуть сохранённый результат либо явную ошибку уже
выполненного запроса, если строки diff не сохраняются. Для сравнения
идентичности определений в памяти допустим уникальный token. Для общего
реестра нужен устойчивый идентификатор. First-class modules и генеративные
функторы для базового плана не обязательны. Функтор `Make ()` может выдать
уникальный phantom-владелец вручную описанной таблице. Для типизированного
in-memory реестра потребовались бы свидетельства равенства типов, например
расширяемый GADT с генеративным конструктором на регистрацию.

## Диагностика, пакеты и совместимость

Проверки распределены между тремя моментами.

- Компилятор OCaml проверяет параметры владельца, форму и scope builder.
- Инициализация возвращает ошибку с целью, путём к узлу и нарушенной
  предпосылкой. Например, `active_pairs / output[2] / missing role B.id`.
  Преобразовывать известный [`Statement.Definition_error`](../lib/typed_sql.mli#L3221)
  в собственную ошибку построения. Выводить версии, DAG, соответствие
  полей и ролей, индексные требования, выбранный K и причины fallback.
  Показывать только шаблон [`Statement.sql`](../lib/typed_sql.mli#L3609).
  [`Statement.inspect`](../lib/typed_sql.mli#L3623) даже без input
  может кодировать константы. Не включать его необработанный вывод в explain.
- Активация проверяет реальный каталог и версию PostgreSQL. Отчёт пакета
  фиксирует стратегию, причины переключения, число ключей и записей.
  Ошибку адаптера хранить с исходной причиной и отдельным сбоем rollback
  по [ADR 0004](adr/0004-runtime-errors.md).

Предлагаемая зависимость `typed-sql-incremental → typed-sql + typed-sql-schema`
даёт чистому анализатору готовый каталог. Если стоимость schema-зависимости
существенна, вынести преобразование в необязательный модуль позднее.
`typed-sql-incremental-caqti-lwt` и `typed-sql-incremental-pgocaml-lwt`
зависят от него и соответствующего [Caqti](../caqti-lwt/typed_sql_caqti_lwt.mli#L238)
или [PG’OCaml](../pgocaml-lwt/typed_sql_pgocaml_lwt.mli#L102) адаптера.
Для PG’OCaml сохранить параметр соединения через функтор либо
полиморфную функцию обёртки. Оба используют `run` и `transaction`,
дополнительный серверный runtime не нужен. SQL и orchestration остаются
разделены. Кеш [`Prepared_cache`](../pgocaml-lwt/typed_sql_pgocaml_lwt.mli#L112)
привязан к соединению, не входит в состояние программы.

Не менять арность `Statement.t`, типы projection, формат snapshot и
закрытые варианты ошибок существующих адаптеров. Новый модуль фасада
может создать конфликт имён при `open Typed_sql`, это отдельное решение о
совместимости. Общие правила реляционного анализа не требуют Lwt или
PostgreSQL. Планы массивов, блокировок и захвата версий диалектны.
Ориентиры платформы — [ограничения пакетов](../dune-project#L26)
и [проверка архитектуры](../lib/check_platform.sh). Для проекта интерфейса
не нужны новые возможности OCaml 5 или PPX для SQL.
