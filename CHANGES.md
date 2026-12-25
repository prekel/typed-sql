# История изменений

## В разработке

## 0.7.0 — 25 декабря 2026

### Добавлено

- `Column.pack` и `Column_filter.predicate` позволяют выбрать колонку по
  внешнему имени из белого списка, сохраняя тип строки и nullable.
  Значения сравнения передаются через параметры.
- `Epoch` переводит время в целые микросекунды Unix и обратно, проверяет
  переполнение при переводе миллисекунд и строит полуоткрытые диапазоны.
  Правила `--type-rules` поддерживают `Typed_sql.Epoch.Timestamptz` и
  `Typed_sql.Epoch.Local_utc`. [Примеры и миграция](doc/column_filters_and_time.md).
- Оба PostgreSQL-дампера принимают `--include-schema` и
  `--include-table-pattern`. Флаг `--strict` проверяет совпадения каждого
  селектора, `--output` атомарно заменяет файл после успешного дампа.
  [Синтаксис масок и проверка обязательных таблиц](doc/schema_snapshot.md#выбор-таблиц-при-дампе).
- `make release-check` теперь запускает `make production-install-check`.
  Проверка устанавливает все девять пакетов в трёх чистых окружениях opam
  без зависимостей для тестов и разработки.

### Изменено

- Дамперы сортируют таблицы по схеме и имени независимо от локали сервера.
  В запись `Schema_dump_options.options` добавлены поля `selectors`,
  `strict` и `output`.
- `typed-sql-schema` объявляет `ocamlformat` 0.29.0 зависимостью для тестов
  генератора.

### Исправлено

- PG’OCaml, текстовый кодек PostgreSQL и диагностика параметров сохраняют
  микросекунды `timestamptz`. Адаптеры отклоняют параметры `Ptime.t` с
  годом 0000 или точностью выше доступной драйверу. PostgreSQL поддерживает
  микросекунды, SQLite через Caqti — миллисекунды.

## 0.6.3 — 7 декабря 2026

### Добавлено

- Benchmark загрузки query cache: синтетическая матрица и собственный v3 JSON,
  разбор JSON, валидация, построение индекса, lookup, аллокации и GC. Отдельно
  измеряется запуск embedded PPX для одного `.ml` в новом процессе.
  [Методика и результаты](doc/query_cache_benchmark.md).

### Изменено

- `typed-sql-ppx` и `typed-sql-pgocaml-ppx` используют новый AST `ppxlib`
  и требуют OCaml 5.3 или новее. Ядро и остальные пакеты поддерживают
  OCaml 4.14.1. Switch для полной сборки по умолчанию использует OCaml 5.5.2.

## 0.6.2 — 27 октября 2026

### Добавлено

- Повторяемый `--include-table SCHEMA.TABLE` в `typed-sql-codegen`,
  `typed-sql-schema-dump` и `typed-sql-pgocaml-schema-dump` выбирает таблицы
  по точным квалифицированным именам, включая quoted identifiers.
  `--exclude-table` имеет приоритет; оба списка проверяются по исходной схеме.
  Порядок таблиц и FK-метаданные сохраняются, отсутствующие имена возвращают
  ошибку. Правила выбора и разбор имён общие для всех трёх CLI.

## 0.6.1 — 26 октября 2026

### Изменено

- Формат query cache v3 содержит общую таблицу типов и ссылки по стабильным
  квалифицированным именам; параметры и поля результата не повторяют nested
  metadata. Reader принимает только v3, поддержка v2 удалена. Кеш нужно
  подготовить заново через `typed-sql-pgocaml-queries prepare`.
- Writer сохраняет читаемый JSON с отдельными строками для query properties,
  type definitions и result fields; codegen встраивает компактный JSON.
  Поиск SQL использует immutable-индекс, type references разрешаются с
  мемоизацией. Дублирующиеся/конфликтующие типы, неизвестные ссылки, циклы и
  глубина более 64 возвращают явные ошибки. [Формат файла](doc/query_cache.md).

## 0.6.0 — 26 октября 2026

### Изменено

- SQL PPX использует только встроенный кеш PostgreSQL Prepare/Describe.
  Собственный parser/inference по schema snapshot, schema-регистрация,
  `Sql.parse`, `Statement_plan.create`, `Schema_codegen.generate_pgocaml_ppx`
  и `typed-sql-codegen --target pgocaml-ppx` удалены без переходных API.
- Оба PPX читают только логический кеш v2; поддержка v1 и сохранённых codecs
  удалена. `Query_bind` содержит типы подстановок и diagnostics; модуль `Sql`
  удалён. В PG’OCaml `Query_cache.entry` добавлены kind и top-level placement
  из общих metadata.
- PG’OCaml PPX использует `PGOCaml.string_of_TYPENAME` и
  `PGOCaml.TYPENAME_of_string` для пользовательских scalar, enum, domain и
  opaque types. Native arrays используют конвертер элемента. Встроенные codecs
  сохраняют PG’OCaml-представления. Ограничения Describe — в
  [руководстве](ppx/README.md#конвертеры-пользовательских-типов).
- Runtime- и PostgreSQL-тесты переведены на встроенные серверные кеши;
  parser/inference-тесты удалены. Решение — в
  [ADR 0005](doc/adr/0005-cache-only-ppx.md).

## 0.5.3 — 21 октября 2026

### Добавлено

- `typed-sql-pgocaml-queries prepare/check` поддерживают `--pp COMMAND`:
  внешний preprocessing раскрывает SQL fragments и quotations до сбора кеша.
  Принимаются OCaml source и binary AST; binary AST сохраняет исходные
  locations. Добавлены офлайн- и PostgreSQL-проверки PPX с `preprocess_impl`,
  включая `let%concat`, общие начало/конец SQL, binds и object output.

### Исправлено

- Совместимый PG’OCaml PPX поддерживает встроенный PostgreSQL `inet`:
  параметры и результаты используют `PGOCaml.inet` с сохранением IPv4/IPv6,
  host bits и длины сетевого префикса. Поддержаны nullable-значения,
  одномерные arrays и domains поверх `inet`; Custom Type Conversions не нужны.

## 0.5.2 — 20 октября 2026

### Добавлено

- Общий `Assignment` для INSERT, UPDATE, UPSERT и MERGE: типизированные
  константы и expressions, оператор `:=`, optional-пропуски и PostgreSQL
  `DEFAULT`. Immutable-списки назначений можно повторно использовать
  в разных builders; значения остаются bind parameters.

### Изменено

- Несовместимое изменение DML API: `Insert.values`, `Update.set` и
  `Insert.Conflict_update.set` принимают списки `Assignment.t` вместо
  последовательных назначений отдельных колонок. Прежние `Insert.set`,
  `Insert.set_expr`, `Insert.default`, `Update.set_expr`, `Update.default`
  и методы `set_opt` / `set_expr_opt` удалены; прежняя форма
  `Insert.Conflict_update.set_expr` также удалена.
- `Insert.rows` принимает списки назначений вместо callbacks.
  `Merge.Assignments` удалён; ветви MERGE принимают общие списки
  `Assignment.t`. Для перехода используйте [руководство по Assignment](doc/assignments.md).
- `Update.set_nullable_expr` сохранён как явное разрешение присвоить
  nullable-выражение обязательной колонке; нарушение `NOT NULL` возвращается
  через канал ошибок execution adapter.
- Schema codegen использует квалифицированный
  `let%map.Typed_sql_codegen.Projection` без отдельного открытия `Let_syntax`.

### Исправлено

- INSERT и UPDATE проверяют владельца целевой колонки даже при одинаковом
  phantom row type у разных таблиц. Чужой descriptor возвращает
  `Invalid_assignment_source`; проверка действует также для
  `Update.set_nullable_expr`.
- `make test-postgres` на PostgreSQL 15–16 пропускает мегазапрос с `MERGE`
  внутри `WITH`, как и остальные интеграционные MERGE-тесты, требующие 17+.

### Документация и тесты

- Добавлено руководство по общим назначениям и миграции DML; примеры
  README, руководств и обзоров query builders переведены на новый API.
- Расширены odoc-комментарии публичного API ядра, backend, adapters,
  schema и PPX: ограничения, типы и смысл диагностик.
- Regression и compile-fail тесты проверяют переиспользование назначений,
  optional-пропуски, владельца колонки, типы, nullability и ограничения
  диалектов.

## 0.5.1 — 17 октября 2026

### Добавлено

- Экспериментальный пакет `typed-sql-ppx`: quotations `%pgsql.query` и
  `%pgsql.query.object` строят `Result_query.t` для SELECT и DML RETURNING,
  `%pgsql.command` — `Command.t` для INSERT/UPDATE/DELETE без результата.
  Подготовленный кеш PostgreSQL используется без доступа к БД при компиляции;
  PPX и его runtime не зависят от PGOCaml, запросы выполняются существующими
  adapters Caqti PostgreSQL и PG’OCaml.
- Прямые `%pgsql.statement` и `%pgsql.statement.object` создают статический
  `Statement.t`. Форма `fun input_pattern -> SQL` задаёт runtime input:
  одиночное значение, tuple или запись; getters читают значения при binding,
  а SQL компилируется при определении Statement. Поддержаны optional binds,
  `${expression}`, `nullable-results`, scalar/tuple/object output и
  `Affected_rows.t` для команд без RETURNING.
- Публичный `Raw_sql.Postgresql` для ручной композиции доверенного SQL:
  `unsafe_sql`, typed `bind`, `select`, `returning`, `command` и аппликативный
  `Raw_sql.Output`. Holes принимают только bind slots и constants; compiler
  проверяет SQL-descriptors и nullable-представления, binding — принадлежность
  слотов Statement. Значения сохраняются как bind parameters.
- Композиция raw SELECT с DSL через set operations, derived tables и CTE;
  raw DML поддерживает PostgreSQL RETURNING и effect-only CTE. Сохраняются
  детерминированная нумерация параметров, shared slots, shape и сведения
  об именах и типах выходных колонок в `Statement.inspect`.
- Общая библиотека логических metadata `typed-sql-ppx.cache` и query cache v2:
  kind SELECT/RETURNING/command и ограничения вложения, без OID и имён
  PG’OCaml codecs. `typed-sql-pgocaml-queries` собирает новые quotations;
  `codegen --target typed-sql-ppx` создаёт отдельный embedded PPX-provider.
- Независимые registry позволяют совместно подключать совместимый PG’OCaml
  PPX и новый cached PPX, постепенно перенося запросы одного приложения.

### Изменено

- Новый cached PPX использует descriptors и codecs typed-sql: `int4` — `int`,
  numeric — `Decimal.t`, date — `Date.t`, timestamptz — `Ptime.t`, timestamp —
  `Local_timestamp.t`, interval — `Interval.t`, arrays — `Pg_array.t`.
  Enum/domain и прочие native-типы сохраняют точные named descriptors.
  Совместимый `typed-sql-pgocaml-ppx` сохраняет прежние PG’OCaml-представления
  и читает кеши v1/v2; для новых quotations требуется кеш v2.
- Raw SQL остаётся PostgreSQL-only. SELECT с data-modifying CTE или внешним
  row lock допускается только на верхнем уровне; неподдержанные kind,
  вложения и SQL-descriptors возвращают явные ошибки. Для raw-контракта
  добавлен `Compile_error.Invalid_raw_sql`; исчерпывающие сопоставления ошибок
  компиляции должны учитывать этот вариант.
- Мегазапрос расширен raw/DSL-композицией и дополнительными сценариями.
  `make coverage-mega` объединяет inline, backend и PostgreSQL integration
  coverage, отдельно показывает backend/adapter и проверяет покрытие
  `projection.ml`. Порог public coverage 96,5% и общий порог 99% сохранены.

### Исправлено

- Compiler проверяет SQL-типы арифметики, числовых агрегатов и текстовых
  функций, даже если mapped codecs имеют совместимые OCaml-представления.
  Совпадение OCaml-типа больше не позволяет обойти требования SQL-операции.
- PostgreSQL multiset передаёт JSON/JSONB через явный CAST к text, сохраняя
  различие JSON null и SQL NULL внутри позиционных строк.
- `Statement.debug_sql` добавляет перевод строки перед терминатором после
  возможного завершающего SQL line comment, чтобы комментарий не поглощал `;`.

### Документация и тесты

- Руководство по cached quotations: Dune, подготовка metadata, runtime input,
  совместная работа PPX, object → record и поэтапная миграция с `pgocaml_ppx`.
- Обзор 40 сценариев SQLx с OCaml-реализациями, отдельными SQL snapshots,
  проверкой MDX и динамическими raw fragments; сравнение относится к API
  и семантике запросов, а не к производительности.
- Regression, compile-fail и PostgreSQL-тесты raw SQL и нового PPX:
  descriptors, nullable binds, чужие slots, границы вложения, codecs,
  одноразовое построение Statement и выполнение через оба adapters.

## 0.5.0 — 15 октября 2026

### Добавлено

- Отдельный режим PG’OCaml PPX с сохранёнными описаниями запросов:
  `typed-sql-pgocaml-queries prepare/check/codegen`, PostgreSQL Prepare/Describe,
  query cache без OID и офлайн-встраивание в Dune. Существующий режим по snapshot
  сохраняется; новый режим не использует собственный SQL parser.
- Общий тест Lwt-транзакции query builder и PG’OCaml PPX выполняется также
  с кешем описаний запросов: object → record, commit, явный rollback и rollback
  при исключении PPX.

### Документация

- Пошаговая проверка snapshot и query cache в существующем приложении,
  включая glob исходников и переключение PPX в Dune. Roadmap разделён на
  независимые ветви parser/inference и Prepare/Describe cache.
- Зафиксировано будущее направление query/command quotations с `Expr.t`
  через raw SQL API и `Statement.with_parameters`. Эти quotations пока
  не реализованы; выполняющие `%pgsql` и `%pgsql.object` сохраняются.

## 0.4.9 — 15 октября 2026

### Добавлено

- Offline PPX: unnest/generate_series в SELECT list и ROWS FROM с известными
  функциями, LATERAL, общим WITH ORDINALITY и NULL padding. Поддержаны nested
  SRF, scalar wrappers, GROUP BY/ORDER BY и INSERT SELECT; контекстные запреты
  проверяются offline и общими compile/runtime fixtures с upstream.

- Offline PPX: unnest/generate_series в FROM с LATERAL и WITH ORDINALITY,
  cardinality/array_length/array_to_string, GROUP BY по полному non-deferrable PK.
  Metadata deferrability добавлены optional-полем таблицы в snapshot v3 и оба
  дампера; новые группы покрыты offline, compile-fail и differential fixtures.

- Общая runtime fixture upstream/offline PPX: граничные значения codecs,
  SQLSTATE и поля ошибок, rollback/savepoints, изоляция и повторное
  выполнение после ошибок. В руководстве PPX добавлена матрица сравнений.
- Offline PPX: E-strings и dollar quoting, LATERAL derived SELECT,
  window functions с WINDOW и frames, UPDATE FROM / DELETE USING,
  проверенные scalar functions, JSON extraction и IS DISTINCT FROM.
- Optional `postgresql_type_modifier` в snapshot v3, schema IR, обоих
  дамперах и schema PPX codegen. Same-type casts сохраняют точную
  PG’OCaml-nullability при достаточных metadata; старые v2/v3 читаются.
- Offline, compile-fail и PostgreSQL-проверки новых групп, включая
  differential fixture с upstream 4.4.0; исходный SQL остаётся статическим.

- PostgreSQL-тест общей транзакции query builder и offline PPX через один
  Lwt-модуль PG’OCaml: взаимная видимость записей, object → record, изоляция
  от второго соединения, commit и rollback, включая исключение quotation.

### Изменено

- Нижняя граница `pgocaml` для offline PPX снижена до 4.3.0. Эта версия
  PG’OCaml требует OCaml младше 5.0; совместимость проверяется на OCaml 4.14.1.

### Исправлено

- Тестовые библиотеки больше не входят в установку пакетов: обычный
  `opam install` не собирает тесты и не требует их зависимостей. Частичные
  package-сборки пропускают тесты недоступных соседних пакетов.
- PG’OCaml-дампер явно передаёт `PGHOST`, если host отсутствует в URI:
  Unix socket из переменной окружения работает и с PG’OCaml 4.3.0.
- Compile-fail проверки PPX учитывают переносы строк diagnostics разных
  версий OCaml; два MDX-примера задают типы явно вместо зависимости от
  версионной печати типов в toplevel.

## 0.4.8 — 15 октября 2026

### Исправлено

- Пороги coverage проверяют все сырые точки `lib/`, как задано контрактом
  ядра. Покрытие других инструментированных пакетов больше не меняет результат
  этой проверки; их показатели остаются в общем отчёте.
- PG’OCaml PPX использует OCaml-модуль schema, собранный codegen и подключённый
  через Dune `pps`; PPX больше не читает JSON при раскрытии запросов.

### Добавлено

- Отдельный `ppx/README.md`: подключение schema PPX через Dune, обновление
  snapshot, примеры запросов и совместимость с object → record converters.
- Offline PG’OCaml PPX: outer/CROSS/USING/NATURAL JOIN, expressions и casts,
  CASE/COALESCE/NULLIF, aggregates/GROUP BY/HAVING, set operations, подзапросы
  и CTE, включая recursive SELECT и DML внутри WITH. Сохранены PostgreSQL
  codecs, column-origin nullability и статический SQL; ограничения точных
  overloads, рекурсии и same-type casts описаны в руководстве PPX.
- Offline PG’OCaml PPX поддерживает JOIN/INNER JOIN с ON, цепочки и self-JOIN.
  Разрешение колонок учитывает aliases и видимость источников; wildcard order,
  типы и nullability сохраняют контракт PG’OCaml, включая object output.
- Offline PG’OCaml PPX: NOT/AND/OR, comparisons, IS NULL, LIKE/ILIKE,
  BETWEEN, фиксированный IN, ANY/ALL, literals в WHERE и LIMIT/OFFSET.
  Enum/domain и одномерные native arrays поддержанных scalar-типов сохраняют
  представления PG’OCaml. SQL имеет только статическую форму; динамические
  `$@list` отложены и дают отдельный diagnostic.
- Snapshot v3 расширен необязательными nested native types и attribute NOT NULL.
  Reader сохраняет поддержку прежних v2/v3; portable DSL codegen не меняется.
- Offline PG’OCaml PPX поддерживает INSERT/UPDATE/DELETE одной таблицы,
  RETURNING, несколько VALUES, DEFAULT и ON CONFLICT с DO NOTHING/DO UPDATE,
  EXCLUDED и WHERE. Команды без RETURNING возвращают unit; результаты
  сохраняют codecs и nullability PG’OCaml.
- Экспериментальный `typed-sql-pgocaml-ppx`: offline SELECT одной таблицы по
  snapshot, WHERE с scalar/optional параметрами, ORDER BY, tuples/objects и
  quoted strings из upstream PR #80. Базовые scalar-типы сохраняют контракт
  PG’OCaml; неподдержанные SQL и codecs дают compile-time diagnostic.

### Изменено

- `typed-sql-codegen` по умолчанию продолжает генерировать descriptors и
  поддерживает `--target pgocaml-ppx` для библиотек схемы, подключаемых к PPX.
- Snapshot writer выпускает версию 3 с точными PostgreSQL-типами колонок;
  reader принимает версии 2 и 3. Оба PostgreSQL-дампера сохраняют новые metadata.
  Представления DSL codegen остаются прежними; PPX требует точных native types.
- `Statement.inspect` и `inspect_exn` без input показывают закодированные
  значения констант, включая литеральные `LIMIT` и `OFFSET`. Параметры из
  input сохраняют неизвестное значение без вызова getters; ошибки кодирования
  констант возвращаются через существующий `Codec_error`.

## 0.4.7 — 12 октября 2026

### Добавлено

- Структурированная обработка нарушений ограничений в Caqti и PG'OCaml:
  общий тип категорий, проверка выбранных полей и доступ к исходной ошибке
  драйвера. При сбое rollback ошибка сохраняет и исходный сбой, и ошибку
  rollback; отмена Lwt остаётся отменой.
- Руководство по классификации ошибок приложения и обработке сбоев транзакций
  через обычный callback API.

### Изменено

- Все пакеты требуют 64-битный OCaml с 63-битным `int`; сборка проверяет
  конфигурацию компилятора и отклоняет 32-битный OCaml.
- `Schema_snapshot.of_string` принимает JSON-снимки только версии 2; файлы
  версии 1 отклоняются.
- SQL identifiers ограничены 63 байтами во всех descriptors, включая SQLite.
  Длинные имена возвращают `Too_long` вместо молчаливого обрезания PostgreSQL;
  ранее допустимые длинные SQLite-имена также отклоняются.
- Деление для `int`, `int64` и `float` возвращает nullable-выражение. Код,
  ожидающий non-null результат, должен явно выбрать default через `Expr.coalesce`.
- Portable-контракт `CURRENT_TIMESTAMP`, `LIKE`, `LOWER` и `UPPER` уточнён:
  сохраняется нативная семантика БД; одинаковое время транзакции, обработка
  регистра и Unicode не обещаются.
- Caqti profiler сообщает ошибки разрешения statement через `Resolve`,
  `Failed Compile` и `Failed Parameter`. Время `prepare` включает разрешение,
  binding и построение/компиляцию динамического DSL внутри `run`.
- Fingerprints различают codecs `array` и `array_list`, поэтому соответствующие
  `Shape` больше не совпадают при разных представлениях результата.
- Ручное создание `Constraint_violation` требует поля `cause`; исчерпывающие
  сопоставления adapter errors учитывают `Rollback_failed`, а сопоставления
  profiler events — новые варианты operation и failure.

### Исправлено

- GraphQL сохраняет различие между отсутствующим аргументом и явным `null`,
  включая поля input objects; позиции элементов списков сохраняются.
- Compiler отклоняет агрегаты текущего DML-уровня в `UPDATE SET`,
  `UPDATE`/`DELETE WHERE`, DML `RETURNING` и conflict-update `SET/WHERE`,
  включая агрегаты внутри коррелированных подзапросов. Прямые агрегаты
  запрещены в каждой строке `INSERT VALUES`. Локальные агрегаты вложенных
  SELECT остаются допустимыми.
- Проверяются SQL-типы сравнений, `CASE`, `COALESCE` и присваиваний, включая
  именованные PostgreSQL-типы.
- Группировка по `CASE` сравнивает условия и сохраняет identity повторно
  используемых bind-параметров между projection и `GROUP BY`.
- Документирован диапазон `Date.t` и отказ при чтении PostgreSQL BC-дат,
  годов после 9999 и бесконечностей; диагностика PG'OCaml уточнена.
- SQLite теперь сохраняет порядок `NULL`, совпадающий с PostgreSQL, а запросы
  с `OFFSET` без `LIMIT` корректно компилируются. Деление на ноль возвращает
  SQL `NULL` в обоих dialects.
- Анализ агрегатов учитывает области видимости коррелированных подзапросов
  в SELECT `WHERE`, `JOIN ON` и `GROUP BY` и проверяет агрегаты в рекурсивных
  CTE, включая `HAVING` и `ORDER BY`. Ветвь рекурсивного CTE также отклоняется,
  если `LEFT JOIN` делает её nullable.
- Коррелированные подзапросы в `DELETE RETURNING` и других DML `RETURNING`
  получают корректную ссылку на целевую строку в PostgreSQL и SQLite.
- PostgreSQL `int` и GraphQL `Int` проверяются на границы signed 32-bit.
  Некорректные композиции nullable- и array-codecs отклоняются, а обработка
  пустых массивов, экранирования, границ индексов и переполнений `Interval`
  стала безопасной.
- Интроспекция схемы PostgreSQL связывает составные ключи с конкретной
  таблицей; codegen сохраняет тип колонки внутри массива. SQLite-типы `TIME`,
  для которых нет совместимого codec, больше не определяются как timestamp.
- Introspection обоих dialects включает обычные уникальные индексы по колонкам
  и пропускает partial/expression indexes. PostgreSQL `INCLUDE`-колонки не входят
  в уникальные ключи; SQLite hidden virtual-table columns пропускаются,
  generated columns сохраняются.

## 0.4.6 — 8 октября 2026

### Добавлено

- Новый пакет `typed-sql-graphql` разбирает запросы с одной query-операцией и
  одним корневым полем, разрешает псевдонимы и переменные `Int`/`String`, а
  также предоставляет функции для JSON-проекций typed-sql. Проверка полей и
  аргументов по схеме приложения остаётся на стороне приложения; фрагменты,
  директивы, мутации и подписки не поддерживаются.
- `Statement.debug_sql` и `debug_sql_exn` создают копируемый SQL со значениями
  параметров для PostgreSQL и SQLite; непредставимые литералы возвращают
  явную ошибку.
- Гайд по выполнению запросов в PostgreSQL expect-тесте и `dune utop`.

### Изменено

- `Query.limit`, `Query.offset` и `Postgresql.Query.fetch_with_ties` рендерят
  числа как bind-параметры. Проверка неотрицательности и гарантии верхней
  границы количества строк сохранены.
- Документация переведена из odoc `.mld` в Markdown; Dune-генерация odoc
  удалена.

## 0.4.5 — 5 октября 2026

### Добавлено

- Операторы `let+`/`and+` в `Projection.Let_syntax` и
  `Aggregate_projection.Let_syntax` для использования без `ppx_let`.

### Изменено

- Публичный модуль `Statement.Parameters` перенесён на верхний уровень как
  `Parameters`; вызовы через прежний путь нужно обновить.
- Примеры DSL используют квалифицированный синтаксис `let%map.Projection`,
  `let%map.Aggregate_projection` и `let%map.Parameters`; исполняемые MDX-примеры
  используют `let+`/`and+`.

## 0.4.4 — 4 октября 2026

### Добавлено

- Типизированный `Merge` для PostgreSQL 17+: обязательные `USING` и `ON`,
  упорядоченные условные ветви `WHEN MATCHED` с UPDATE, DELETE или DO NOTHING
  и `WHEN NOT MATCHED` с INSERT или DO NOTHING. Compiler проверяет область
  видимости, типы и уникальность назначений, пустые и недостижимые ветви,
  а также агрегаты, скрытые в коррелированных подзапросах.
- Источники MERGE из таблиц, derived relations, VALUES и CTE, включая relations
  с выведенными полями. `Merge.returning` возвращает типизированные поля target
  и source; `Merge.command` сообщает число изменённых строк.
- CTE в обоих направлениях: CTE служит источником MERGE, а MERGE с RETURNING
  или без него может быть телом изменяющего CTE. Все действия выполняются одним
  атомарным statement через Caqti или PG’OCaml.
- Regression, compile-fail, SQL snapshots и PostgreSQL integration tests,
  включая откат при constraint violation и повторном изменении одной target row.

### Изменено

- Размещение изменяющих CTE проверяется compiler: они допустимы только у
  корневого statement. `WITH RECURSIVE` непосредственно у MERGE отклоняется;
  рекурсивный SELECT внутри USING и источник из внешнего рекурсивного CTE
  поддерживаются.
- Survey-примеры JQ-40 и KY-50 используют реализованный `Merge` API.

## 0.4.3 — 4 октября 2026

### Добавлено

- `Statement.inspect` и `inspect_exn` возвращают SQL отдельно от диагностики:
  dialect, параметры с типами и необязательными значениями, описание выходных
  колонок и cardinality, вид запроса и дерево выбора статических и динамических
  ветвей.
- Portable `AVG` и числовые `CAST` с nullable-вариантами; PostgreSQL numeric
  aggregates и преобразования с точным `Decimal.t` результатом.
- `Update.with_target` для коррелированных выражений и
  `Update.set_nullable_expr` для явного присваивания nullable-выражения колонке
  `NOT NULL`.

### Изменено

- Survey-примеры показывают выведенные типы statements. `make fmt-mdx`
  форматирует OCaml-блоки, сохраняя проверяемые SQL-снимки.
- Удалена зависимость `stdio` из test/dev-setup пакетов.

## 0.4.2 — 3 октября 2026

### Добавлено

- `Query.cross_join` и `Query.Aggregate.cross_join` явно задают декартово
  произведение таблиц; PostgreSQL и SQLite генерируют `CROSS JOIN` без
  искусственного условия соединения.
- Публичные типы ошибок компиляции, привязки параметров и SQL-рендеринга,
  а также идентификаторы и диалекты поддерживают `sexp_of` для структурной
  диагностики.

### Изменено

- `Statement.sql` и `Statement.sql_exn` выбирают диалект через конструкторы
  верхнеуровневого типа `sql_dialect`; для привязки параметров используются
  структурные причины ошибок вместо строковых сообщений.
- Документация и адаптеры выполнения используют единый API выбора диалекта.

## 0.4.1 — 3 октября 2026

### Добавлено

- Совместимость SQL-диалекта проверяется по типу statement: `Statement.sql` и
  `Statement.sql_exn` принимают верхнеуровневые селекторы `postgresql` и
  `sqlite`, а неподдерживаемый диалект нельзя передать при компиляции.
- `Dialect.supports` связывает исключённые диалекты (`Not_postgres` и
  `Not_sqlite`) с наборами планов, собранных для statement.
- `Statement.Sql_error` сообщает понятную причину ошибок из throwing-варианта
  SQL-рендеринга.

## 0.4.0 — 3 октября 2026

### Добавлено

- `Statement.with_parameters ~dialect` собирает несколько statements с общими
  параметрами и типом input. Callback возвращает аппликативное значение;
  методы `params.query_many`, `params.query_one`, `params.query_optional`,
  `params.expect_one`, `params.expect_optional` и `params.command` компилируют
  statements при создании модуля и сообщают об ошибке через
  `Statement.Definition_error`.
- `Dialect.portable`, `Dialect.postgresql` и `Dialect.sqlite` дают typed witness
  выбора диалектов для статических и динамических statements.
- `params.optional_expr` связывает nullable input с nullable и non-null views
  одного bind slot. PostgreSQL pagination принимает nullable runtime-параметры
  через `params.non_negative_int_opt`, `Postgresql.Query.limit_param_opt` и
  `offset_param_opt`; `None` передаётся как SQL `NULL`, а отрицательный `Some`
  отклоняется при binding до выполнения.
- Statements без runtime-параметров компилируются напрямую через
  `Statement.query_many`, `query_one`, `query_optional`, `expect_one`,
  `expect_optional` и `command`; их тип input равен `unit`.

### Изменено

- `Statement.Parameters.t` стал непрозрачным аппликативным типом. Значения
  параметров нужно объединять через `let%map`/`and` или `let+`/`and+`; прямое
  использование результата `params.expr` как `Expr.t` больше не компилируется.
- Типизированный `Dialect.witness` заменил `Dialect.kind` и plain `Dialect.t`
  в конструкторах. `Statement.Portable` и `Statement.For_dialect` удалены.
  Portable witness компилирует PostgreSQL и SQLite; concrete witness
  ограничивает statement одним диалектом.
- Удалены `Statement.no_params`, `Statement.map_input` и прежние статические
  `_exn`-конструкторы. `Statement.Dynamic` теперь требует `~dialect` и отклоняет
  неподдерживаемый dialect до вызова callback.
- `Statement.Dynamic` сохранён для формы SQL, зависящей от input. Каждый
  конструктор получает весь input; для вложенных inputs getters статических
  параметров явно читают нужные поля одного общего типа input.

## 0.3.8 — 2 октября 2026

### Добавлено

- `Statement.no_params` фиксирует тип входа статического statement как `unit`
  без объявления runtime-параметров.
- `Typed_sql_pgocaml_lwt.Make(Pgocaml)` подключает execution-адаптер к
  существующему Lwt-модулю PG’OCaml: `run`, кэш и транзакции принимают
  соединения приложения без приведения типов.
- `Typed_sql_schema_pgocaml_lwt.Make(Pgocaml)` подключает интроспектор к
  тому же соединению без приведения типов. CLI
  `typed-sql-pgocaml-schema-dump` и Caqti-дампер используют одни
  catalog-запросы и преобразование в `Schema_ir`, принимают повторяемый
  `--exclude-table` и создают одинаковый JSON snapshot.

### Изменено

- Schema IR, snapshot и codegen перенесены из `typed-sql` в отдельный пакет
  `typed-sql-schema`; интроспекция вынесена из execution-адаптеров в
  `typed-sql-schema-caqti-lwt` и `typed-sql-schema-pgocaml-lwt`.
  Прежние пути OCaml API удалены. Имена CLI и формат генерируемого кода не
  меняются; сгенерированный модуль зависит только от `typed-sql`.
- PostgreSQL integration suite принимает версии 15–18 и позволяет выбрать
  `pg_config` через `TYPED_SQL_PG_CONFIG`. Полный набор проверен на 15.19 и
  18.6, включая оба адаптера и дампера схемы.

### Исправлено

- Генератор корректно создаёт код для PostgreSQL enum с метками `Ok` и
  `Error`: конструкторы результата теперь указываются явно.
- При выводе `Statement.Definition_error` теперь отображаются диалект и причина
  ошибки компиляции, в том числе при запуске inline-тестов.

## 0.3.7 — 1 октября 2026

### Добавлено

- PostgreSQL `Postgresql.Expr.equals_any` и `equals_any_list` выполняют batch
  lookup одним array bind-параметром через `= ANY`. `Db_type.Postgresql.array`
  сохраняет размерности и `NULL`-элементы, а `array_list` предоставляет
  одномерный список без `NULL`; SQLite отклоняет PostgreSQL-only запросы.
- `typed-sql-schema-dump` и `typed-sql-codegen` поддерживают повторяемый
  `--exclude-table SCHEMA.TABLE` с точным сопоставлением имён, включая
  заключённые в кавычки идентификаторы. Отсутствующая таблица вызывает ошибку;
  внешние ключи оставшихся таблиц сохраняются.

### Изменено

- Минимальная версия OCaml снижена до 4.14.1 для ядра и обоих execution
  backend. `make create_switch OCAML_VERSION=4.14.1` создаёт switch с выбранной
  версией; по умолчанию используется 5.1.1.
- `make deps` и `make deps_all` используют сохранённые `.opam`-файлы всех трёх
  пакетов без предварительного запуска Dune. Зависимость `str` удалена из
  метаданных пакета: эта библиотека поставляется с OCaml.

## 0.3.6 — 1 октября 2026

### Добавлено

- PostgreSQL `Postgresql.Query.for_update` добавляет `FOR UPDATE`, адресное
  `OF` и `SKIP LOCKED`; SQL помещает блокировку после сортировки и пагинации,
  а конкурентный выбор проверен на двух транзакциях.
- Добавлена финальная сортировка результатов `UNION`, `UNION ALL`, `INTERSECT`
  и `EXCEPT` по выбранным выходным полям через необязательный аргумент
  `order_by` у существующих функций объединения. Поле должно быть выбрано
  ровно один раз простой колонкой в левой ветви.
- `Statement.choose_dialect` объединяет заранее скомпилированные PostgreSQL- и
  SQLite-варианты в один portable statement с одинаковыми типами input и
  output; адаптер выбирает вариант по dialect соединения.
- `Cte.recursive_relation` и `Query.from_cte_relation` позволяют строить
  рекурсивные CTE со структурными полями, выведенными из anchor. Добавлены
  рекурсивные JOIN и `Query.select_one_relation` для anchor-строки без `FROM`.
- PostgreSQL-only `Postgresql.Query.fetch_with_ties` и
  `fetch_with_ties_param` сохраняют все строки, равные граничной строке
  страницы. Операция требует `ORDER BY` и сбрасывает доказательство верхней
  границы кардинальности.
- Добавлены `Postgresql.string_agg` и вариант `Postgresql.string_agg_nullable`
  для nullable-входов. Оба объединяют текстовые значения заданным разделителем
  и поддерживают локальный `ORDER BY`.
- PostgreSQL introspection и snapshot версии 2 сохраняют `enum`, домены,
  массивы, `json`, `jsonb`, `interval`, `timestamp without time zone` и
  именованные типы, включая прямой `inet`. Чтение snapshot версии 1 сохранено.
- Добавлены PostgreSQL codecs для локального timestamp, interval, JSON и
  многомерных массивов с границами и `NULL`-элементами. Caqti и PG’OCaml
  поддерживают новые типы при выполнении запросов.
- Генератор схемы создаёт модули для `enum` и доменов. Правила типов позволяют
  подключить пользовательский codec к именованному, базовому типу или
  отдельной колонке, в том числе представить timestamp прикладным `float`.
- `typed-sql-schema-dump` сохраняет схему живой PostgreSQL-базы в JSON.
  SQL-миграция тестовой схемы проверяется живой интроспекцией; сохранённый
  snapshot и сгенерированный OCaml-модуль хранятся в `test/schema/`.

### Изменено

- `make check` теперь включает все три отчёта покрытия; порог отдельного
  `make coverage-mega` повышен с 60% до 67,7%. Отчёт mega-запроса проверяет
  модули построения запросов и рендеринга; новые модули схемы и PostgreSQL
  codecs проверяются в основных отчётах покрытия.
- Порог публичного `make coverage` установлен на 96,5% сырого покрытия.
- Некорректная таблица назначения DML теперь возвращает явную ошибку
  компиляции. Внутренние `assert false` заменены проверкой инвариантов с
  диагностикой.

## 0.3.5 — 30 сентября 2026

### Добавлено

- `Query.exists_expr` возвращает не допускающее `NULL` булево выражение для
  проекции. Коррелированный `EXISTS (SELECT 1 ...)` проверен на SQLite и
  PostgreSQL; пустая выборка даёт `false`.
- `Values.create` и `Values.create_dynamic` создают типизированный источник
  строк для `FROM`, `INNER JOIN` и `LEFT JOIN`. Компилятор проверяет дескрипторы,
  ширину и database types строк, а также отклоняет внешние ссылки и агрегаты.
- `Insert.Columns` и `Insert.from_select` добавляют `INSERT ... SELECT` с
  проверкой порядка, принадлежности и database types целевых колонок.
  Поддерживаются CTE, операции множеств, `RETURNING` и conflict actions;
  синтаксис SQLite для `ON CONFLICT` после `SELECT` разрешается явным `WHERE`.
- Регрессионные, compile-fail и интеграционные проверки новых операций для
  SQLite и PostgreSQL; примеры в обзоре query builders обновлены.
- Отдельный `make coverage-mega` измеряет покрытие от одного сложного
  PostgreSQL-запроса с порогом 60% и без влияния на основные отчёты покрытия.
- Mega-запрос проверяется expect snapshot и выполняется на временном сервере
  PostgreSQL 18; форматирование вложенных JSON-подзапросов стало читаемее.

## 0.3.4 — 25 сентября 2026

### Добавлено

- `Expr.coalesce` для замены SQL `NULL` значением по умолчанию и
  `Query.select_one` для scalar `SELECT` без `FROM` с кардинальностью
  `exactly_one`.
- Воспроизводимый PostgreSQL 18 integration suite через Caqti и PG’OCaml;
  portable SQL cases выполняются и сравниваются на PostgreSQL и SQLite.
- Ограниченный PG’OCaml `Prepared_cache` с ключом по SQL и типам параметров,
  LRU-вытеснением и явным освобождением statements на connection.
- Привязка типа параметра в PostgreSQL `IS NULL`, устраняющая ошибку
  `could not determine data type of parameter`.

### Изменено

- PostgreSQL 18.6 runtime-проверки и ограничения API задокументированы;
  остальные major versions PostgreSQL пока не проверялись.
- Повторное выполнение простого запроса через PG’OCaml `Prepared_cache` на
  PostgreSQL 18.6 показало 1,96× ускорение в локальном benchmark.

## 0.3.3 — 25 сентября 2026

### Добавлено

- `Query.Aggregate` и `Query.aggregate_one` для ungrouped aggregate-запросов с
  доказанной кардинальностью `exactly_one`. `Aggregate_projection` ограничивает
  результат агрегатными выражениями и их композициями.
- Portable `SUM(int)`, `SUM(float)`, `MIN` и `MAX` для типов с явным
  `Db_type.Orderable` witness. Пустая группа и набор из одних `NULL` дают
  `None` для `SUM`, `MIN` и `MAX`.
- Точный `Decimal.t` и PostgreSQL `numeric`: агрегаты `SUM(int64)`,
  `SUM(numeric)`, `MIN(numeric)` и `MAX(numeric)`, codecs обоих адаптеров,
  introspection, schema snapshot и generator. SQLite явно отклоняет
  `numeric`; JSON multiset не принимает numeric-поля.
- Примеры SQL для новых агрегатов в `query_test` и отдельные проверки
  разбора `Decimal`.
- `Aggregate_projection.Let_syntax` для сборки агрегатов через `let%map` и
  `and` с сохранением гарантии наличия агрегатного выражения.

### Изменено

- Локальный switch и `make create_switch` используют OCaml 5.1.1;
  `make deps_all` закрепляет совместимый с ним `bisect_ppx`.
- Разбор `Decimal` удаляет завершающие нули до создания большого числа;
  публичная сигнатура уточняет проверки локальности агрегатов и ограничения
  точных чисел.

### Ограничения

- SQLite сравнивает сохранённые timestamp-значения как текст. Для
  хронологического `MIN`/`MAX` значения, записанные вне адаптера, должны иметь
  согласованный формат UTC; смешанные смещения часового пояса меняют порядок.

## 0.3.2 — 24 сентября 2026

### Добавлено

- `Projection.multiset_agg` для сбора строк текущей aggregate-группы с
  поддержкой `FILTER`, aggregate-local `ORDER BY` и вложенных коллекций.
- Поддержка OCaml 5.1.1 для core и обоих execution backend; примеры и тесты
  именованных кортежей вынесены отдельно и собираются только на OCaml 5.5+.

## 0.3.1 — 23 сентября 2026

### Добавлено

- `Query.where_optional_param` для nullable expression в static statement.
  Комбинатор рендерит `(parameter IS NULL OR predicate)`, поэтому optional
  filter не меняет SQL shape и не требует dynamic statement.

## 0.3.0 — 23 сентября 2026

### Добавлено

- Типизированные derived tables: завершённый `SELECT` с проверяемыми
  table/column descriptors можно использовать в `FROM`, JOIN и `UPDATE ... FROM`.
- Структурные поля промежуточной relation через `Query.select_relation` и
  `Derived_table.Fields`: типы выводятся из expressions, SQL-имена назначаются
  автоматически, а внешний запрос получает типизированные expressions без
  повторного объявления phantom row, таблицы и колонок.
- Portable `UNION`, `UNION ALL`, `INTERSECT` и `EXCEPT`; PostgreSQL получает
  `INTERSECT ALL` и `EXCEPT ALL`. Renderer оборачивает каждую ветвь, сохраняя
  её локальные `ORDER BY`, `LIMIT` и `OFFSET`.
- Non-recursive и recursive typed CTE с лексически ограниченными handles для
  `SELECT`, DML с `RETURNING` и команд.
- Hints `MATERIALIZED` и `NOT MATERIALIZED` для SELECT CTE. В SQLite для них
  требуется версия 3.35 или новее.
- PostgreSQL-only data-modifying CTE через `Postgresql.Cte.returning` и
  `Postgresql.Cte.command`.
- `Statement.sql` и `Statement.sql_exn` позволяют получить SQL статического
  statement без input и без запуска parameter getters.

### Изменено

- Кардинальность SELECT стала частью типовой модели: `many`, `at_most_one` и
  `exactly_one` распространяются через query builder и проверяются при
  создании statement.
- Добавлены `Query.limit_one` и `Query.select_exactly_one`, а также строгие
  `query_one`/`query_optional` и runtime-конструкторы `expect_one`/
  `expect_optional` для случаев, где гарантия появляется только из схемы или
  бизнес-инварианта.
- Публичный контракт кардинальности и его ограничения полностью описаны в
  `lib/typed_sql.mli`; добавлены regression, compile-fail и adapter tests.

## 0.2.0 — 17 сентября 2026

### Добавлено

- Статические statements: запрос и его SQL-планы создаются один раз при
  инициализации OCaml-модуля, а выполнение принимает одно типизированное
  input-значение.
- `Statement.Dynamic.Portable` с `query_many`, `query_one`, `query_optional` и
  `command` для безопасной runtime-компиляции SQL-формы из input без cache.
- Явные ошибки runtime-компиляции dynamic statement в `Statement.sql`, Caqti
  Lwt и PG'OCaml Lwt adapters.
- Runtime slots через `params.column` и `params.expr` без отдельного
  аппликативного descriptor параметров.
- Примеры десятипараметрического input на обычном кортеже, labeled tuple и
  record. Для переиспользуемых statements рекомендуется модуль операции с
  вложенным `Input.t`, `statement` и getters от Jane Street `ppx_fields_conv`.
- Проверяемые runtime `LIMIT`/`OFFSET` и `Statement.choose` для конечного набора
  заранее скомпилированных SQL shapes.
- ADR с обоснованием статического API и рассмотренными альтернативами.

### Изменено

- Caqti Lwt и PG'OCaml Lwt предоставляют единый `run`; cardinality задаётся
  конструкторами `query_many`, `query_one`, `query_optional` и `command`.
- `Compiler`, `Compiled_query` и `Compiled_command` стали внутренней границей
  ядра и backend adapters.
- `Expr.param` переименован в `Expr.constant`: прямые OCaml-значения в DSL
  считаются константами времени создания statement, а runtime-значения входят
  только через `Statement.parameters`.
- Публичные `Dialect.t`, `Statement.binding_error` и `Statement.sql_error`
  больше не раскрывают равенство с типами внутренней библиотеки; backend
  преобразует dialect и ошибки явно.

### Удалено

- Публичные `fetch`, `fetch_one`, `fetch_opt`, `execute`, compiled-варианты и
  `Dialect_specific` в execution adapters.

## 0.1.2 — 16 сентября 2026

### Добавлено

- Статические dialect requirements для выражений, условий, projections,
  запросов и DML. Portable statements принимают PostgreSQL и SQLite witnesses,
  а dialect-specific операции отклоняются несовместимым compiler witness ещё
  при typechecking.
- `Postgresql.Query.having` для PostgreSQL `HAVING` без `GROUP BY` и
  compile-fail проверки распространения requirements через scalar subqueries,
  projections и assignments.
- `Typed_sql_caqti_lwt.Dialect_specific` для явного выполнения
  dialect-specific statements с проверкой dialect текущего connection.

### Изменено

- `Compiler.compile` и `Compiler.compile_command` принимают типизированные
  `Dialect.postgresql`/`Dialect.sqlite`; runtime-выбор для portable statements
  вынесен в `compile_portable` и `compile_portable_command`.
- Обычные функции Caqti adapter принимают только portable statements, а
  PG'OCaml adapter — statements, совместимые с PostgreSQL.
- `Insert.default`, `Update.default` и PostgreSQL `HAVING` накапливают
  PostgreSQL requirement вместо поздней ошибки SQLite compiler.
- `Projection` реализует `Base.Applicative.S2`, сохраняя dialect requirement
  при аппликативной композиции.

## 0.1.1 — 16 сентября 2026

### Добавлено

- Portable UPSERT с conflict target, `DO UPDATE`,
  типизированными ссылками на existing/excluded rows и `RETURNING`.
  `Insert.Conflict_update` строит assignments через pipeline, поддерживает
  optional fields и условие `DO UPDATE … WHERE`.
- Caqti adapter получил opt-in profiling событий, bounded top-K profiler и
  выполнение заранее созданных `Compiled_query`/`Compiled_command` с проверкой
  dialect.

## 0.1.0 — 15 сентября 2026

### Добавлено

- Portable expressions: `IN`/`NOT IN`, `BETWEEN`, `IS DISTINCT FROM`,
  арифметика, `CASE`, string functions и concatenation.
- `DISTINCT`, `COUNT`, `COUNT DISTINCT`, `GROUP BY`, `HAVING` и
  aggregate validation.
- Correlated `EXISTS`, scalar subqueries и `IN (subquery)`.
- Timestamp with time zone через `Ptime.t` и `CURRENT_TIMESTAMP`.
- Отдельный SQL `DATE` через абстрактный `Date.t`, включая Caqti/PG'OCaml
  codecs, schema introspection и codegen.
- Валидируемый `Uuid.t` и нативный UUID codec для core, Caqti, PG'OCaml,
  introspection и codegen.
- Multi-row `INSERT`, SQL `DEFAULT`, `UPDATE ... FROM`, условные assignments
  и portable `Insert.on_conflict_do_nothing` для PostgreSQL/SQLite.
- Transaction helpers и portable constraint classification в Caqti и PG'OCaml
  adapters.
- Явная ошибка `Codec of string` для отказов mapped codec на encode и decode.
- Dialect-neutral `Schema_ir`, PostgreSQL/SQLite introspection через Caqti и
  generator OCaml table/column/projection descriptors с relational metadata.
- Сгенерированный schema source теперь компилируется downstream-тестом;
  коллизии нормализованных имён разрешаются стабильными числовыми суффиксами.
- `Schema_snapshot` сохраняет schema IR в JSON версии 1; `typed-sql-codegen`
  генерирует OCaml из snapshot без БД. Добавлена зависимость от Yojson.
- Отдельные `make coverage` для публичного API и `make coverage-all` для
  полного набора ядра. Релизные результаты — 97,85% и 100,00% соответственно.
- PostgreSQL/SQLite golden tests, compile-fail fixtures и расширенный SQLite
  `:memory:` integration test для новых SQL-возможностей.
- Compiler benchmark теперь отдельно измеряет маленькие запросы и shapes с
  20/100 условиями `WHERE` или выражениями `ORDER BY`.
- Полная odoc-документация интерфейсов приложения, backend-контракта и
  Caqti/PG'OCaml execution adapters.
- Адаптер `typed-sql-pgocaml-lwt`, собираемый без подключения к PostgreSQL.

### Изменено

- Полный интерфейс приложения и документация находятся в одном
  `lib/typed_sql.mli`. Реализации ядра собраны без отдельных `.mli`, а facade
  реэкспортирует только пользовательский контракт.
- `typed-sql.backend` предоставляет авторам adapters codec views, packed
  parameters, projection decoder, templates и shape. Конструкторы доступны
  только для pattern matching.
- `typed-sql.private` используется отдельными white-box тестами и не влияет на
  метрику покрытия публичного API.
- `Projection` реализует `Base.Applicative.S` и `Let_syntax`; Lwt-обёртка
  PG'OCaml реализует `Base.Monad.S`.
- `Query.from` начинает builder, а `Query.select` завершает его. В README,
  документации и тестах SELECT/DML используют локальные `Query.(...)`,
  `Insert.(...)`, `Update.(...)` и `Delete.(...)`.
- Compiler разделён на normalization, validation, dialect lowering и rendering.
  Unsupported operations завершаются capability error до генерации SQL.
- Renderer строит канонический многострочный SQL как документ с отдельными
  текстовыми фрагментами, bind slots, переносами и отступами. `sql`, `pp` и
  execution adapters используют один formatter-based путь.
- Shape учитывает identity mapped codec и projection layout, но не parameter
  values, generated source IDs, aliases или connections.
