# Сохранение схемы для offline codegen

`Schema_snapshot.to_string` сохраняет `Schema_ir.t` в JSON,
`Schema_snapshot.of_string` восстанавливает его и возвращает `Result.t`.
Эти операции чистые. Файл хранит metadata схемы, а не строки из таблиц или
параметры подключения.

Writer выпускает версию 3 с корневыми полями `version` и `tables`. Reader
принимает версии 2 и 3; снимки версии 1 и неизвестных версий отклоняет.
Основные поля соответствующей версии обязательны; отсутствие optional-значения
представлено `null`. Необязательные расширения таблиц и колонок описаны ниже.
Версия 2 не содержит `postgresql_type`: при чтении оно
остаётся отсутствующим, а повторная запись создаёт версию 3 с `null`.

```json
{
  "version": 3,
  "tables": [
    {
      "schema": "public",
      "name": "people",
      "columns": [
        {
          "name": "id",
          "db_type": { "kind": "int64" },
          "nullable": false,
          "default": null,
          "generated": false,
          "primary_key_position": 1,
          "postgresql_type": { "schema": "pg_catalog", "name": "int8" }
        }
      ],
      "foreign_keys": [],
      "unique_constraints": []
    }
  ]
}
```

`db_type.kind` принимает `bool`, `int`, `int64`, `float`, `numeric`, `text`,
`bytes`, `date`, `timestamp` (с часовым поясом),
`timestamp_without_timezone`, `interval`, `json`, `jsonb`, `uuid`, `enum`,
`domain`, `array`, `named` или `unsupported`. Для `enum` записываются
`schema`, `name` и `labels`; для `domain` — `schema`, `name` и вложенный `base`;
для `array` — вложенный `element`. `named` хранит `schema` и `name` типа,
требующего пользовательского codec. `unsupported` требует дополнительное
строковое поле `database_type`, например
`{"kind":"unsupported","database_type":"numeric(20,4)"}`. Snapshot сохраняет
неизвестный SQL-тип; без правила codegen возвращает явную ошибку.

При интроспекции PostgreSQL встроенные `text`, `varchar` и `bpchar` записываются
как `{"kind":"text"}` и генерируют `Db_type.text` (`string`). Ограничение длины
`varchar(n)` и размер `char(n)` не меняют portable descriptor; точный typmod
сохраняется в optional PostgreSQL metadata. PostgreSQL продолжает
проверять длину при записи; `char(n)` также сохраняет серверную семантику
дополнения пробелами и их сравнения.

`postgresql_type` хранит точную пару PostgreSQL catalog identifiers `schema`
и `name` либо `null`. Оба PostgreSQL-дампера сохраняют её для каждой колонки;
SQLite и вручную созданные descriptors по умолчанию её не задают. Например,
`smallint` и `integer` имеют одинаковый `db_type.kind = "int"`, но разные
native names `int2` и `int4`. Для enum/domain/array здесь сохраняется имя самого
типа колонки; точные native types вложенных элементов или domain bases этим
полем не задаются. Codegen использует portable `db_type`. Snapshot валидирует
identifiers, но не проверяет соответствие native имени portable descriptor.

Версия snapshot остаётся **3**. Обновлённые PostgreSQL-дамперы добавляют
необязательные поля колонки:

- `postgresql_type_info` — рекурсивное описание native type. Каждый узел
  содержит `schema`, `name` и `kind`: `scalar`, `enum` с `labels`, `domain` с
  вложенным `base`, `array` с вложенным `element` либо `opaque` для прочих типов.
  Native имя внешнего узла должно совпадать с `postgresql_type`.
- `postgresql_attribute_not_null` — boolean из `pg_attribute.attnotnull`.
  Сохраняет свойство колонки независимо от domain constraints и portable
  `nullable`.

Например, domain над smallint сохраняет base `{ "schema": "pg_catalog",
"name": "int2", "kind": "scalar" }`, а array integer — element с `int4`.
Вложенные native types не восстанавливаются из portable descriptors догадкой.
Codegen использует прежний `db_type` и не меняет представления DSL.

Когда новые metadata отсутствуют, writer опускает эти поля; reader также
принимает для них JSON null. Прежние v3 без расширений и v2 по-прежнему читаются.
В `foreign_keys` каждый объект содержит `columns` — список имён колонок,
`referenced_schema` — строку или `null`, `referenced_table` — строку и
`referenced_columns` — список имён. В `unique_constraints` каждый объект
содержит `name` — строку или `null` — и `columns` — список имён.

`default` сохраняется как непрозрачная строка SQL либо `null`.
`primary_key_position` — целое число либо `null`. Snapshot проверяет структуру
документа и SQL identifiers по правилам `Identifier`, но не проверяет
существование referenced tables или корректность relational constraints.

`postgresql_type_modifier` — необязательный signed 32-bit integer с сырым
`pg_attribute.atttypmod`. Например, `varchar(10)` хранит `14`, а `numeric(8,2)` —
`524294`. Значение `-1` означает известное отсутствие modifier; пропущенное поле
или `null` означает отсутствие metadata. Оба дампера сохраняют его одинаково;
SQLite его не задаёт. Генератор descriptors использует `db_type`.

Сериализатор сохраняет порядок таблиц, колонок, ключей и колонок внутри ключей.
Это существенно для projections и разрешения коллизий OCaml-имён. Порядок
полей JSON-объектов фиксирован при записи и свободен при чтении. Выход имеет
отступы и завершающий перевод строки. Повторная сериализация восстановленной
схемы даёт тот же канонический текст.

Reader отклоняет неизвестные версии, неизвестные и повторные поля, пропущенные
обязательные поля и значения неверного JSON-типа. Diagnostics содержат путь,
например `$.tables[0].name: SQL identifier must not be empty`. Ошибки разбора
JSON относятся к корню `$`.

## CLI

`typed-sql-schema-dump` из пакета `typed-sql-schema-caqti-lwt` и
`typed-sql-pgocaml-schema-dump` из `typed-sql-schema-pgocaml-lwt` читают PostgreSQL
схему и создают одинаковый JSON snapshot. Оба принимают необязательный
PostgreSQL URI и повторяемые `--include-table SCHEMA.TABLE` и
`--exclude-table SCHEMA.TABLE`. Без URI
подключение берёт параметры из `PGHOST`, `PGPORT`, `PGUSER`, `PGDATABASE` и
`PGPASSWORD`. PG’OCaml дампер поддерживает стандартные host, port, user,
password и database в URI, а также `?host=/path/to/socket`; остальные
URI-параметры отклоняет.

`typed-sql-codegen` устанавливается с `typed-sql-schema`.
`typed-sql-codegen schema.json` читает файл, `typed-sql-codegen -` читает stdin.
Он генерирует OCaml descriptors для query DSL.
`typed-sql-codegen --type-rules rules.json schema.json` применяет правила
пользовательских типов. Повторяемый параметр
`--include-table SCHEMA.TABLE` оставляет только перечисленные таблицы,
`--exclude-table SCHEMA.TABLE` исключает перечисленные таблицы. Оба параметра
можно повторять и сочетать: без `--include-table` выбираются все таблицы,
затем применяются исключения. При пересечении списков исключение имеет
приоритет. Повторение одного имени не дублирует таблицу; порядок таблиц остаётся
таким же, как в исходной схеме, независимо от порядка аргументов.
Имена сопоставляются по точной паре схемы и таблицы с учётом регистра.
Для имён с точкой, кавычкой или пробелом используйте quoted SQL identifiers:
`--include-table '"schema.name"."table name"'`.

Например, получить snapshot только двух таблиц и сгенерировать descriptors:

```sh
typed-sql-pgocaml-schema-dump \
  --include-table public.users \
  --include-table public.orders --output schema.json
typed-sql-codegen schema.json > generated_schema.ml
```

Чтобы сохранить полный snapshot и выбирать таблицы только при генерации `.ml`,
задавайте фильтры у codegen:

```sh
typed-sql-codegen \
  --include-table public.users \
  --include-table public.orders schema.json > generated_schema.ml
```

Оба списка проверяются по исходной схеме до фильтрации. Любое отсутствующее
имя завершает CLI с ошибкой, даже если другое правило фильтрации скрывает эту
таблицу. Не повторяйте в codegen исключение, уже применённое при создании
snapshot: таблица там отсутствует и поэтому считается неизвестной.
FK-метаданные выбранных таблиц сохраняются, даже если они ссылаются на
невыбранную таблицу; связанные таблицы автоматически не добавляются.
Фильтры дампера применяются после интроспекции: чтение каталогов PostgreSQL
по-прежнему охватывает всю доступную схему.

### Выбор таблиц при дампе

Оба дампера поддерживают повторяемые аргументы `--include-schema SCHEMA`
и `--include-table-pattern SCHEMA.GLOB`. Схема задаётся точно. Маска
сопоставляется со всем именем таблицы с учётом регистра. Звёздочка
`*` означает любую последовательность, включая пустую. Для буквальных
звёздочки и обратной косой черты используйте `\*` и `\\`.
Другие escape-последовательности и незавершённое экранирование дают код 2.
Символы `%`, `_`, `?`, скобки и пробелы обычные. Точку внутри имени
заключайте вместе с именем в двойные кавычки, кавычку внутри них удваивайте.
Кавычки сохраняют смысл маски. Например, `'"a.b"."Mixed.\*""_%"'`
выбирает таблицу `Mixed.*"_%` из схемы `a.b`. Используйте одинарные
кавычки оболочки, чтобы звёздочку не раскрыла сама оболочка.

Точные имена, схемы и маски образуют объединение. Без включающих аргументов
выбираются все видимые пользовательские таблицы. Системные схемы
`information_schema` и `pg_*` исключены при чтении каталога. Запросы
к каталогу статические. Все значения селекторов обрабатываются в памяти.
Исключения применяются последними. Таблицы выводятся один раз с побайтовой
сортировкой по схеме и имени независимо от локали сервера.

| Ситуация | Поведение |
| --- | --- |
| Отсутствует точное имя из `--include-table` или `--exclude-table` | Код 1, например `included table not found: public.sample_a` |
| Схема или маска не дали совпадений | Пустой вклад в выборку, возможен успешный дамп с `tables: []` |
| Задан `--strict` | Каждая схема и маска должна найти хотя бы одну таблицу до исключений. Иначе код 1 с `schema matched no tables` или `table pattern matched no tables` |
| Таблица существует вне выборки | Пропускается без ошибки, допустима в `--exclude-table` |

```sh
typed-sql-pgocaml-schema-dump --strict \
  --include-schema archive \
  --include-table-pattern 'public.sample_*' \
  --include-table public.sample_a \
  --output schema.json
```

`--output` пишет временный файл рядом с целевым и заменяет его после
успешной записи и закрытия. При ошибке исходный дамп остаётся на месте.
Без этого аргумента JSON идёт в stdout. Для обновления существующего дампа
замените `> schema.json` на `--output schema.json`, иначе оболочка очистит
файл до запуска программы.

### Проверка исчезнувших таблиц в CI

Если осталась `sample_b`, маска `sample_*` пройдёт строгую проверку даже
после удаления `sample_a`. Для первого запуска сохраните дамп командой
`typed-sql-schema-dump --strict --include-table-pattern 'public.sample_*' --output schema.json`.
При последующих запусках передайте все имена из предыдущего успешного
дампа той же выборки как обязательные. Скрипт передаёт аргументы напрямую,
включая имена с пробелами и кавычками.

```python
import json
import subprocess
from pathlib import Path

path = Path("schema.json")
previous = json.loads(path.read_text(encoding="utf-8"))

def quote(name):
    return '"' + name.replace('"', '""') + '"'

args = ["typed-sql-schema-dump", "--strict",
        "--include-table-pattern", "public.sample_*", "--output", str(path)]
for table in previous["tables"]:
    name = quote(table["schema"]) + "." + quote(table["name"])
    args.extend(["--include-table", name])
subprocess.run(args, check=True)
```

Новые совпадения попадут в следующий дамп автоматически. При намеренном
изменении состава выборки обновите список обязательных имён. Точные
селекторы сами включают таблицы в выборку.

При использовании `Typed_sql_schema_backend.Schema_dump_options` из OCaml
к записи `{ uri; included_tables; excluded_tables }` добавьте поля
`selectors = []; strict = false; output = None`. Для разбора новых аргументов
используйте `parse_args` и передавайте всю запись в `select_tables`.
Вызов `filter_tables` для прежних точных списков сохраняет порядок входа.

### Правила типов

В [примере фильтрации и времени](column_filters_and_time.md) показаны
кодеки epoch, параметры сравнения и миграция типов OCaml.

Конфигурация пользовательских кодеков может выглядеть так.

```json
{
  "version": 1,
  "rules": [
    {
      "priority": 10,
      "sql_type": "timestamp without time zone",
      "column": "public[.]events[.]elapsed_seconds",
      "module": "App_codecs.Elapsed_seconds"
    },
    {
      "priority": 0,
      "sql_type": "pg_catalog[.]inet",
      "column": null,
      "module": "App_codecs.Inet"
    }
  ]
}
```

`sql_type` и `column` — регулярные выражения с совпадением по всей строке.
Хотя бы одно из них должно быть задано. `column` имеет вид
`schema.table.column`; правила проверяются по убыванию `priority`, при равном
приоритете — в порядке файла. Каждое правило ссылается на OCaml-модуль с
`type t` и `val db_type : t Db_type.t`. Его `Db_type.map` может задать
собственный encoder и decoder даже для базового SQL-типа. Для именованного
типа представление следует оборачивать в `Db_type.Postgresql.named`, чтобы
параметр получил нужное приведение SQL-типа. Правило для отдельной колонки
применяется и к базовым типам, например timestamp или integer. Правило для
элемента массива применяется внутри массива; его codec обязан кодировать
отдельный элемент. Фильтр `column` сохраняет полное имя колонки и при выборе
codec элемента массива. При изменении правил Dune должен пересобрать generated
модуль и приложение, содержащее указанные OCaml-модули.

Результат выводится в stdout после успешного разбора и генерации. При ошибке
stdout пуст, diagnostic находится в stderr, exit code равен 1. Неправильное
число аргументов даёт exit code 2; `--help` и `-h` выводят справку с кодом 0.
Перенаправление stdout средствами shell может заранее создать или очистить
выходной файл. Для атомарного обновления сначала пишите во временный файл и
переносите его в исходный каталог только после успешной генерации. Пример —
`test/schema/regenerate.sh`.

Snapshot и сгенерированный `.ml` обновляются отдельным шагом после изменения
схемы. CLI не применяет миграции и не обращается к БД. Обычная сборка
использует сохранённый `.ml` без повторной генерации; тест может проверить его
совпадение с результатом CLI.

SQLite-интроспекция включает только полные уникальные индексы по именованным
колонкам. Partial и expression indexes пропускаются целиком: `Schema_ir`
не хранит их предикаты и выражения, поэтому они не могут быть представлены
как безусловные ограничения `UNIQUE`.

SQLite-интроспекция пропускает скрытые колонки virtual tables (`hidden=1`),
но сохраняет generated columns. Объявленный `TIME` остаётся неподдерживаемым
типом и требует явного codec-правила; он не преобразуется в timestamp.

Unique constraints в snapshot включают обычные unique indexes PostgreSQL
и SQLite, если индекс состоит только из колонок и не имеет предиката.
Expression и partial indexes не представляются безусловным ограничением.
PostgreSQL `INCLUDE`-колонки не входят в список уникальных ключей.

Optional поле таблицы `postgresql_primary_key_deferrable` хранит deferrability
primary key: `false` означает immediate constraint, `true` — deferrable.
Отсутствие поля или `null` означает
отсутствие PK либо неизвестные metadata; значение не восстанавливается по
`primary_key_position`. Оба PostgreSQL-дампера читают `pg_constraint.condeferrable`.
Writer сохраняет версию 3; старые v2/v3 читаются. Portable descriptors не меняются.
