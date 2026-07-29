# database/ — Esquema completo de la BD central (PostgreSQL 18)

Fuente de verdad del esquema. **Sin migraciones hasta producción**
(PROYECTO.md § 6): cambiar el esquema = editar estos archivos y reconstruir
la BD desde cero. Los seeders reponen los datos.

## Esquemas por dominio

Cada dominio vive en su **propio esquema de PostgreSQL**; `public` queda solo
para extensiones y funciones de infraestructura transversal
(`public.set_updated_at` / `public.forbid_change`) — **cero tablas en
public**. Toda referencia SQL (DDL, queries de sqlc, seeds) va **siempre
calificada** `esquema.tabla`: nada depende del `search_path`.

| #   | Esquema         | Contenido                                                                                                          |
| --- | --------------- | ------------------------------------------------------------------------------------------------------------------ |
| 01  | `org`           | `business_settings` (singleton), `warehouses`, `branches`                                                          |
| 02  | `access`        | `users`, `roles`, `permissions`, `role_permissions`, `user_roles`, `refresh_tokens`, `audit_events`                |
| 03  | `terminals`     | `terminals` (incluye heartbeat de sync), `terminal_enrollment_codes`, `terminal_credentials`                       |
| 04  | `catalog`       | `product_categories`, `brands`, `products`, `product_presentations`, `product_barcodes`                            |
| 05  | `customers`     | `customers`                                                                                                        |
| 06  | `sales`         | `sales`, `sale_items`, `payments`, `sale_documents`                                                                |
| 07  | `inventory`     | `stock_movements` (kardex), `warehouse_stock` (proyección), `inventory_counts`, `inventory_count_items`, vista `stock_levels` |
| 08  | `cash`          | `cash_sessions`, `cash_movements`                                                                                  |
| 09  | `purchases`     | `suppliers`, `purchases`, `purchase_items`                                                                         |
| 10  | `sync`          | `changefeed` (+ secuencia `changefeed_seq`), `server_state` (epoch), `sync_ingest_log`, `ingest_failures`, `idempotency_keys` |
| 11  | `reports`       | `reports` (estado + cola SKIP LOCKED de reportes en segundo plano)                                                 |
| 12  | `notifications` | `notifications` (campanita web/mobile; no sincroniza al POS)                                                       |
| 13  | `logs`          | telemetría HTTP `requests` + satélites 1:1 (`request_queries/bodies/headers/agents/errors`, `responses`)           |

Los enums viven en el esquema de su dominio (`catalog.unit_type`,
`sales.payment_method`, `inventory.movement_type`…).

## Estructura y orden de ejecución

`init.sql` orquesta todo con `\ir` (rutas relativas al propio archivo).
`tables/`, `triggers/` e `indexes/` van **particionados por dominio** — un
archivo por dominio, misma numeración en las tres carpetas — para que ningún
archivo crezca hasta volverse ilegible:

| Orden | Archivo/carpeta                    | Contenido                                                                                                                                                             |
| ----- | ---------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 1     | `schemas.sql`                      | Los 13 esquemas de dominio, con COMMENT                                                                                                                               |
| 2     | `extensions.sql`                   | `pg_trgm` (uuidv7 es core en PG 18)                                                                                                                                   |
| 3     | `sequences.sql`                    | `sync.changefeed_seq` — solo la consume `sync.next_changefeed_seq()`                                                                                                  |
| 4     | `enums/*.sql`                      | Un archivo por enum; **valores en español**                                                                                                                           |
| 5     | `tables/01..13_*.sql`              | Tablas por dominio + COMMENT; **sin FK**                                                                                                                              |
| 6     | `tables/99_relations.sql`          | **TODAS las FK** del esquema (convención: relaciones al final, panorama de corrido). Sin FK a propósito: `logs.*`, `audit_events`, `ingest_failures`, `idempotency_keys`, `changefeed` |
| 7     | `functions.sql`                    | Infraestructura transversal: `set_updated_at`, `forbid_change`, `next_changefeed_seq` (advisory lock: seq en orden de commit), `track_change` / `track_warehouse_stock` / `touch_user`, `apply_stock_movement`, `logs.ensure_partitions` / `drop_partitions_older_than` |
| 8     | `triggers/01..12_*.sql`            | Triggers por dominio: `updated_at`, publicación en changefeed y **guardas de inmutabilidad** (las funciones guarda de un solo dominio viven aquí, no en functions.sql). Nunca lógica de negocio |
| 9     | `views.sql`                        | `inventory.stock_levels` — verificación del kardex contra la proyección                                                                                               |
| 10    | `indexes/01..13_*.sql`             | Únicos (`ux_`), FK e índices de consulta (`ix_`) por dominio; incluye los únicos parciales de **idempotencia semántica** sobre `stock_movements` y `cash_movements`   |
| 11    | `SELECT logs.ensure_partitions(1)` | Particiones mensuales iniciales de la telemetría                                                                                                                      |
| —     | `seeds/system.sql`                 | Roles, permisos, otorgamientos (**estado deseado**: revoca lo que sobre en roles de sistema) + `business_settings` + epoch inicial (idempotente, corre siempre)        |
| —     | `seeds/dev.sql`                    | Datos de prueba (pendiente; ver PLAN.md T3)                                                                                                                           |

## Uso

```sh
# construir desde cero (BD vacía)
psql "$DATABASE_URL" -f database/init.sql
psql "$DATABASE_URL" -f database/seeds/system.sql

# cuando exista el Taskfile (PLAN.md): task db:reset / task db:seed:dev
# (db:reset dropea los 13 esquemas de dominio + public y reconstruye)
```

## Convenciones (resumen de PROYECTO.md § 6-7)

- PK `uuid DEFAULT uuidv7()`; las filas nacidas en el POS traen su id de la
  terminal. Excepciones: `business_settings` y `sync.server_state`
  (singletons, PK boolean) y `sync.changefeed` (PK compuesta).
- Dinero `bigint` `*_cents`. Unidades: `unit_type` = `UNIDAD | G | ML | CM`
  (unidades **base enteras**; Kilo, Litro, Docena… son presentaciones con
  `factor`). Stock, kardex y conteos en `bigint` (unidades base); solo la
  cantidad de una línea de venta/compra es `numeric(10,3)` (unidades de la
  presentación), con CHECK de que `cantidad × factor` sea entero.
- Fechas `timestamptz` (+ `occurred_at`/`sold_at` = momento real según el
  origen offline).
- Organización: **toda sucursal exige un almacén** (`branches.warehouse_id
  NOT NULL`, inmutable tras crearla); varias sucursales pueden compartir uno.
  El stock cuelga siempre de almacenes.
- Catálogo en 3 capas: `products` (concepto + unidad base de stock) →
  `product_presentations` (cómo se vende/compra: factor y precio) →
  `product_barcodes` (N códigos por presentación). El kardex va SIEMPRE en
  unidad base (vender un six-pack mueve −6).
- Impuestos: precios finales con IGV **contenido**; clasificación fiscal del
  catálogo **latente** (los snapshots de la venta van en 0 en v1; la tasa
  real llega con `fiscal_config` en F3).
- Identificadores en inglés; **valores de enums en español** (mayúsculas ASCII).
- Todo objeto que acepte `COMMENT` va comentado en español (esquemas
  incluidos). Las particiones mensuales de `logs` reciben su COMMENT al
  crearse (`logs.ensure_partitions` lo pone).
- FKs siempre `ON DELETE RESTRICT` (excepción documentada:
  `refresh_tokens.replaced_by_id` → `SET NULL`) y siempre indexadas. Tablas
  sin FK a propósito: ver cabecera de `tables/99_relations.sql`.
- Tablas-libro (`stock_movements`, `payments`, `cash_movements`,
  `sync_ingest_log`, `audit_events`, …) son **inmutables por trigger**
  (`forbid_change` o guardas de transición columna a columna): corregir =
  crear el movimiento contrario (`corrects_movement_id`,
  `reverses_cash_movement_id`) o un conteo físico que genere AJUSTEs.
- Stock y dinero **nunca** se guardan como saldos editables:
  `inventory.warehouse_stock` es una **proyección** cuyo único escritor es el
  trigger del kardex; la vista `stock_levels` existe solo para verificar que
  proyección y kardex coinciden.
- Sync: los triggers `track_change`/`track_warehouse_stock` publican las
  tablas maestras en `sync.changefeed` (una fila por entidad, `seq` en orden
  de commit vía advisory lock); el pull lee `WHERE seq > $cursor ORDER BY seq`
  con límite GLOBAL. El RBAC viaja como snapshot completo por pull (no está
  en el changefeed; cambiar `user_roles` "toca" la fila del usuario).
- `logs`: particionado mensual por `created_at` (PK incluye la clave de
  partición), retención = `DROP` de partición vía
  `logs.drop_partitions_older_than(n)`, escritura asíncrona desde el server y
  redacción previa (headers sensibles fuera; bodies de `/auth/*` y
  `/terminals/enrollment` jamás). Backups críticos pueden excluirlo:
  `pg_dump --exclude-schema=logs`.
