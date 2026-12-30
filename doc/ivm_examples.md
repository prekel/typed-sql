# Шесть примеров обслуживания представлений

Приложение к [ADR 0006](adr/0006-incremental-view-maintenance.md).
OCaml-блоки используют [существующий DSL](../lib/typed_sql.mli#L1455).
Табличные модули для краткости объявлены вручную. Как и в
[`Schema_codegen.generate_table`](../schema/schema_codegen.ml#L573),
`row` различает таблицы, а функция доступа строит `Expr.t`.
Далее `bigint` соответствует `Db_type.int64`. У всех исходных таблиц
ненулевой PK `id`, если не оговорено иное. Колонки исходных таблиц
NOT NULL. В SQL опускаем квалификацию `app`, кавычки и технические aliases.
Параметры нумеруются заново в каждой команде.

```ocaml
open! Base
open Typed_sql
open Infix

module Entity (Name : sig val name : string end) = struct
  type row
  let table : row Table.t = Table.v_exn ~schema:"app" Name.name
  let id_column = Column.v_exn table "id" Db_type.int64
  let id r = Expr.column r id_column
end

module Active (Name : sig val name : string end) = struct
  include Entity (Name)
  let active_column = Column.v_exn table "active" Db_type.bool
  let active r = Expr.column r active_column
end

module A = Active (struct let name = "a" end)
module B = Active (struct let name = "b" end)
module C = Active (struct let name = "c" end)

module Pairs = struct
  type row
  let table : row Table.t = Table.v_exn ~schema:"app" "active_pairs"
  let a_id_column = Column.v_exn table "a_id" Db_type.int64
  let b_id_column = Column.v_exn table "b_id" Db_type.int64
end
```

## Общая часть предлагаемого SQL

Первый SELECT в каждом сценарии показывает смысл Q. Второй блок задаёт
предлагаемое наполнение рабочего отношения N после DML. Это эскизы
планов PostgreSQL. В них видны конкретные условия, которые обязан вывести
компилятор. Приложение задаёт только Q, цель и ключ. Примеры 2–6 выходят
за рамки MVP. Миграция создаёт для каждой цели отдельную рабочую таблицу
с теми же полями и PK, пустую на границе каждой транзакции. Блокировка
программы исключает конкурирующее использование. Транзакция делает
следующие шаги для каждой цели.

1. Заполнить N исходным Q с ограничением K на новом состоянии. Для
   полного плана выбрать весь Q и заменить K на TRUE с обеих сторон.
2. Удалить из M только старые строки внутри K, которых в N больше нет.
   Вставить из N отсутствующие полные строки. Получить два потока
   `RETURNING` либо только число изменений. Обновление полезного поля
   даёт одну строку каждого знака. В N уже проверена уникальность по PK.
3. Очистить N. При сбое откатить все шаги вместе с исходным DML.

Например, для третьего сценария после заполнения `next_delivery`
общий хвост плана выглядит так. Обе команды видят изменения предыдущих
команд своей транзакции. Индекс N по `id` нужен и для проверки отсутствия.

```sql
DELETE FROM delivery AS m
WHERE m.id = ANY($1::bigint[])
  AND NOT EXISTS (
    SELECT 1 FROM next_delivery AS n
    WHERE n.id = m.id AND n.code IS NOT DISTINCT FROM m.code
  )
RETURNING m.id, m.code;

INSERT INTO delivery(id, code)
SELECT n.id, n.code FROM next_delivery AS n
WHERE NOT EXISTS (SELECT 1 FROM delivery AS m WHERE m.id = n.id)
RETURNING id, code;

DELETE FROM next_delivery;
```

После DELETE для каждого ключа N в M осталась либо та же строка, либо
ничего. Поэтому в INSERT достаточно сравнить ключ. Если ключ исходного
ответа ошибочно неуникален, нарушение PK в N прерывает транзакцию.
Этот алгоритм предполагает отсутствие ссылок на временно удаляемые строки
и сторонних эффектов на M. Возврат всех строк дорог, для большой выдачи
нужно оставлять разность в БД.

## 1. Активные пары

```ocaml
let query =
  Query.(
    from A.table
    |> cross_join B.table
    |> where (fun (a, b) -> (A.active a =$ true) &&. (B.active b =$ true))
    |> select (fun (a, b) -> Projection.pair (A.id a) (B.id b)))
```

```sql
CREATE TABLE active_pairs (
  a_id bigint NOT NULL, b_id bigint NOT NULL, PRIMARY KEY (a_id, b_id)
);
CREATE INDEX pairs_by_b ON active_pairs(b_id, a_id);

SELECT a.id, b.id FROM a CROSS JOIN b
WHERE a.active = $1 AND b.active = $2;
```

Оба boolean bind равны TRUE. Активны A={1}, B={7,8}. При вставке
активной A(2) ожидаются `+(2,7), +(2,8)`. Для единственной изменённой
роли K равен `a_id = ANY($1)` в удалении из цели. В наполнении N
на номер параметра влияют ещё и константы Q.

```sql
INSERT INTO next_pairs(a_id, b_id)
SELECT a.id, b.id FROM a CROSS JOIN b
WHERE a.active = $1 AND b.active = $2 AND a.id = ANY($3::bigint[]);
```

При одновременной вставке B(9) добавляются также `+(1,9), +(2,9)`.
В общем хвосте K равен `a_id ∈ I_A OR b_id ∈ I_B`. Для наполнения N
можно разбить область на непересекающиеся ветви и проверить обе формы
плана. Вторая ветвь исключает пересечение, списки всегда без NULL.

```sql
INSERT INTO next_pairs(a_id, b_id)
SELECT a.id, b.id FROM a CROSS JOIN b
WHERE a.active = $1 AND b.active = $2 AND a.id = ANY($3::bigint[])
UNION ALL
SELECT a.id, b.id FROM a CROSS JOIN b
WHERE a.active = $1 AND b.active = $2 AND b.id = ANY($4::bigint[])
  AND NOT (a.id = ANY($3::bigint[]));
```

PK источников и оба порядка индекса цели дают поиск по любой роли.
При низкой селективности проверить индексы по `(active,id)`. Деактивация
или удаление A(2) убирает прежний срез, даже если его новый SELECT пуст.
Если обе роли ссылаются на одну таблицу, один список надо передать обеим.

## 2. Заказы, клиенты и товары

```ocaml
module Orders = struct
  include Entity (struct let name = "orders" end)
  let customer_id r = Expr.column r (Column.v_exn table "customer_id" Db_type.int64)
  let product_id r = Expr.column r (Column.v_exn table "product_id" Db_type.int64)
end
module Customers = Active (struct let name = "customers" end)
module Products = struct
  include Entity (struct let name = "products" end)
  let price r = Expr.column r (Column.v_exn table "price" Db_type.int64)
end

let order_prices =
  Query.(
    from Orders.table
    |> inner_join Customers.table ~on:(fun o c -> Orders.customer_id o =. Customers.id c)
    |> inner_join Products.table ~on:(fun (o, _) p -> Orders.product_id o =. Products.id p)
    |> where (fun ((_, c), _) -> Customers.active c =$ true)
    |> select (fun ((o, _), p) -> Projection.pair (Orders.id o) (Products.price p)))
```

```sql
CREATE TABLE order_prices (id bigint PRIMARY KEY, price bigint NOT NULL);
CREATE INDEX orders_customer ON orders(customer_id, id);
CREATE INDEX orders_product ON orders(product_id, id);

SELECT o.id, p.price FROM orders o
JOIN customers c ON o.customer_id = c.id
JOIN products p ON o.product_id = p.id WHERE c.active = $1;
```

Заказы 10 и 11 активного клиента 3 ссылаются на товар 5. Цена 100→120
даёт `−(10,100), −(11,100), +(10,120), +(11,120)`.
Три входа поиска — изменённые id заказов, клиентов и товаров, каждый
включает старые и новые значения. Таблица `dirty_orders(id PRIMARY KEY)`
содержит K и очищается после хвоста. Для M проверяем `m.id ∈ K`.

```sql
INSERT INTO dirty_orders(id)
SELECT unnest($1::bigint[])
UNION SELECT id FROM orders WHERE customer_id = ANY($2::bigint[])
UNION SELECT id FROM orders WHERE product_id = ANY($3::bigint[]);

INSERT INTO next_prices(id, price)
SELECT o.id, p.price FROM dirty_orders k JOIN orders o ON o.id = k.id
JOIN customers c ON o.customer_id = c.id
JOIN products p ON o.product_id = p.id WHERE c.active = $1;
```

Достаточно новых заказов при обратном обходе, поскольку все изменённые
и удалённые заказы уже внесены в K напрямую. Для неизменённого заказа
оба FK прежние. Если пропущен каскад удаления, обоснование рушится.
PK справочников гарантируют не более одной цены на заказ. `unnest` здесь
способ показать серверную загрузку K, доступность этого узла в DSL
не предполагается. Можно загрузить те же id пакетной вставкой.

## 3. LEFT JOIN с запаздывающей доставкой

```ocaml
module Shipment = struct
  type row
  let table : row Table.t = Table.v_exn ~schema:"app" "shipment"
  let order_id r = Expr.column r (Column.v_exn table "order_id" Db_type.int64)
  let code_column = Column.v_exn table "code" Db_type.int64
end

let delivery =
  Query.(
    from Orders.table
    |> left_join Shipment.table ~on:(fun o s -> Orders.id o =. Shipment.order_id s)
    |> select (fun (o, s) ->
      Projection.pair (Orders.id o) (Expr.nullable_column s Shipment.code_column)))
```

```sql
CREATE UNIQUE INDEX one_shipment ON shipment(order_id);
CREATE TABLE delivery (id bigint PRIMARY KEY, code bigint);

SELECT o.id, s.code FROM orders o LEFT JOIN shipment s ON o.id = s.order_id;
```

Одна доставка на заказ. Первая доставка `(order_id=10,code=82)` даёт
`−(10,NULL), +(10,82)`. Удаление последней даёт обратный diff.
K объединяет оба id заказа и оба `shipment.order_id` каждого изменения.

```sql
INSERT INTO next_delivery(id, code)
SELECT o.id, s.code FROM orders o LEFT JOIN shipment s ON o.id = s.order_id
WHERE o.id = ANY($1::bigint[]);
```

Индекс правой стороны обеспечивает единственность, слева и в цели есть PK.
Перенос доставки 10→11 требует двух родителей. Ограничение только правых
строк теряет NULL-строку или создаёт ложное отсутствие.

## 4. Статистика по группам

```ocaml
module Events = struct
  include Entity (struct let name = "events" end)
  let team r = Expr.column r (Column.v_exn table "team" Db_type.int64)
end

let stats =
  Query.(
    from Events.table
    |> group_by (fun e -> Events.team e)
    |> select (fun e -> Projection.pair (Events.team e) Expr.count_all))
```

```sql
CREATE TABLE stats (team bigint PRIMARY KEY, n bigint NOT NULL);
CREATE INDEX events_team ON events(team);
SELECT team, count(*) FROM events GROUP BY team;
```

В группе 1 одно событие, в группе 2 два. Перенос единственного события
1→2 даёт `−(1,1), −(2,2), +(2,3)`. K = {1,2} по old/new team.

```sql
INSERT INTO next_stats(team, n)
SELECT team, count(*) FROM events
WHERE team = ANY($1::bigint[]) GROUP BY team;
```

В M ограничиваем `team`. Пустая группа исчезает. Фильтр по идентификатору
изменённого события дал бы ложное `(2,1)`. Для добавления MIN по времени
проверить индекс `(team,event_time)`. Повторный расчёт группы корректен
и после удаления текущего минимума.

## 5. Ромб зависимостей

V1 и V2 содержат id, активные в соответствующих парах таблиц.
V3 пересекает их, V4 оставляет только положительные id из V3.

```ocaml
module V1 = Entity (struct let name = "v1" end)
module V2 = Entity (struct let name = "v2" end)
module V3 = Entity (struct let name = "v3" end)

let v1 =
  Query.(
    from A.table
    |> inner_join B.table ~on:(fun a b -> A.id a =. B.id b)
    |> where (fun (a, b) -> (A.active a =$ true) &&. (B.active b =$ true))
    |> select (fun (a, _) -> Projection.expr (A.id a)))

let v2 =
  Query.(
    from B.table
    |> inner_join C.table ~on:(fun b c -> B.id b =. C.id c)
    |> where (fun (b, c) -> (B.active b =$ true) &&. (C.active c =$ true))
    |> select (fun (b, _) -> Projection.expr (B.id b)))

let v3 =
  Query.(
    from V1.table
    |> inner_join V2.table ~on:(fun x y -> V1.id x =. V2.id y)
    |> select (fun (x, _) -> Projection.expr (V1.id x)))

let v4 =
  Query.(
    from V3.table
    |> where (fun x -> V3.id x >$ 0L)
    |> select (fun x -> Projection.expr (V3.id x)))
```

```sql
CREATE TABLE v1 (id bigint PRIMARY KEY);
CREATE TABLE v2 (id bigint PRIMARY KEY);
CREATE TABLE v3 (id bigint PRIMARY KEY);
CREATE TABLE v4 (id bigint PRIMARY KEY);

SELECT a.id FROM a JOIN b USING (id) WHERE a.active = $1 AND b.active = $2;
SELECT b.id FROM b JOIN c USING (id) WHERE b.active = $1 AND c.active = $2;
SELECT v1.id FROM v1 JOIN v2 USING (id);
SELECT id FROM v3 WHERE id > $1;
```

При активных A(7), C(7) вставка активной B(7) даёт `+(7)` в каждой
из четырёх целей. PK всех таблиц достаточны. В K каждого узла объединяем
изменённые id непосредственных родителей. Между командами выполняется
общий хвост соответствующей цели, V3 читает уже обновлённые V1 и V2.

```sql
INSERT INTO next_v1(id)
SELECT a.id FROM a JOIN b USING (id)
WHERE a.active = $1 AND b.active = $2 AND a.id = ANY($3::bigint[]);
INSERT INTO next_v2(id)
SELECT b.id FROM b JOIN c USING (id)
WHERE b.active = $1 AND c.active = $2 AND b.id = ANY($3::bigint[]);
INSERT INTO next_v3(id)
SELECT v1.id FROM v1 JOIN v2 USING (id) WHERE v1.id = ANY($1::bigint[]);
INSERT INTO next_v4(id)
SELECT id FROM v3 WHERE id > $1 AND id = ANY($2::bigint[]);
```

Запуск V3 после первого родителя с пометкой «уже обработан» потеряет 7.
При изменении только V2 и пустом diff V1 путь V2→V3 всё равно обязателен.

## 6. NOT EXISTS и первая оплата

```ocaml
module Payments = struct
  include Entity (struct let name = "payments" end)
  let order_id r = Expr.column r (Column.v_exn table "order_id" Db_type.int64)
end

let unpaid =
  Query.(
    from Orders.table
    |> where (fun o ->
      from Payments.table
      |> where (fun p -> Payments.order_id p =. Orders.id o)
      |> not_exists)
    |> select (fun o -> Projection.expr (Orders.id o)))
```

Внутренний builder заканчивается `not_exists` согласно
[`Query.not_exists`](../lib/typed_sql.mli#L1727).

```sql
CREATE TABLE unpaid (id bigint PRIMARY KEY);
CREATE INDEX payments_order ON payments(order_id);
SELECT o.id FROM orders o
WHERE NOT EXISTS (SELECT 1 FROM payments p WHERE p.order_id = o.id);
```

Заказ 10 без платежей. Первый платёж даёт `−(10)`, второй и удаление
одного из двух дают пустой diff, удаление последнего даёт `+(10)`.
K объединяет затронутые id заказов и старые и новые FK платежей.

```sql
INSERT INTO next_unpaid(id)
SELECT o.id FROM orders o WHERE o.id = ANY($1::bigint[])
AND NOT EXISTS (SELECT 1 FROM payments p WHERE p.order_id = o.id);
```

Поиск по PK заказа и индексу платежей восстанавливает даже отсутствующую
строку M. Реестр зависимостей только от вернувшихся платежей не заметил
бы самую первую вставку.
