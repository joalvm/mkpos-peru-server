-- =============================================================================
-- functions.sql — Funciones de infraestructura (trigger functions y helpers).
-- Regla del proyecto: los triggers son solo de infraestructura e integridad
-- (timestamps, changefeed de sync, proyección de stock, guardas de
-- inmutabilidad); la lógica de negocio vive en Go, nunca aquí. Las guardas
-- específicas de un dominio (venta, caja, conteos) viven junto a sus triggers
-- en triggers/NN_dominio.sql; aquí solo lo transversal.
-- =============================================================================

-- Mantiene updated_at en cada UPDATE. Se ata con trigger BEFORE UPDATE a toda
-- tabla mutable; así ningún código puede olvidar actualizar la fecha.
CREATE FUNCTION public.set_updated_at() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    NEW.updated_at := now();
    RETURN NEW;
END;
$$;

COMMENT ON FUNCTION public.set_updated_at() IS
    'Trigger function: fija updated_at = now() en cada UPDATE de la fila; garantiza la fecha de última modificación sin depender de la aplicación.';


-- Asigna el siguiente seq del changefeed EN ORDEN DE COMMIT. El advisory lock
-- transaccional serializa las transacciones que escriben tablas publicadas:
-- el lock se libera recién en COMMIT/ROLLBACK, así es imposible que un pull
-- vea seq=42 commiteado mientras seq=41 sigue en una transacción abierta
-- (hueco que perdería cambios para siempre al avanzar el cursor). El costo es
-- serializar la escritura de tablas publicadas: irrelevante al volumen de una
-- cadena de minimarkets. Única vía legítima de obtener un seq.
CREATE FUNCTION sync.next_changefeed_seq() RETURNS bigint
LANGUAGE plpgsql AS $$
BEGIN
    PERFORM pg_advisory_xact_lock(hashtext('sync.changefeed'));
    RETURN nextval('sync.changefeed_seq');
END;
$$;

COMMENT ON FUNCTION sync.next_changefeed_seq() IS
    'Devuelve el siguiente seq del changefeed serializando con pg_advisory_xact_lock: los seq quedan en orden de commit y el cursor del pull nunca salta cambios aún no commiteados. Única forma válida de consumir sync.changefeed_seq.';


-- Trigger function genérica de publicación: registra en sync.changefeed que
-- la fila NEW cambió (una fila por entidad; UPSERT reasigna el seq). Se ata
-- AFTER INSERT OR UPDATE a toda tabla publicada al POS cuya PK sea la columna
-- id. Las tablas publicadas sin columna id usan su función propia
-- (sync.track_warehouse_stock).
CREATE FUNCTION sync.track_change() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO sync.changefeed (table_name, row_id, seq)
    VALUES (TG_TABLE_NAME, NEW.id::text, sync.next_changefeed_seq())
    ON CONFLICT (table_name, row_id) DO UPDATE SET seq = EXCLUDED.seq;
    RETURN NEW;
END;
$$;

COMMENT ON FUNCTION sync.track_change() IS
    'Trigger function genérica del changefeed: marca la fila NEW como cambiada (UPSERT en sync.changefeed con seq nuevo en orden de commit). Se ata AFTER INSERT OR UPDATE a cada tabla publicada al POS con PK id.';


-- Publica warehouse_stock en el changefeed. Función propia porque su PK es
-- compuesta (warehouse_id, product_id): row_id = "warehouse_id:product_id".
CREATE FUNCTION sync.track_warehouse_stock() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO sync.changefeed (table_name, row_id, seq)
    VALUES ('warehouse_stock',
            NEW.warehouse_id::text || ':' || NEW.product_id::text,
            sync.next_changefeed_seq())
    ON CONFLICT (table_name, row_id) DO UPDATE SET seq = EXCLUDED.seq;
    RETURN NEW;
END;
$$;

COMMENT ON FUNCTION sync.track_warehouse_stock() IS
    'Trigger function del changefeed para inventory.warehouse_stock (PK compuesta): row_id = warehouse_id:product_id. Se ata AFTER INSERT OR UPDATE a warehouse_stock.';


-- "Toca" al usuario dueño de la fila de user_roles: el RBAC viaja al POS como
-- snapshot completo dentro de la fila de users en el pull, así que cambiar
-- roles debe republicar al usuario aunque la fila de users no cambie.
CREATE FUNCTION sync.touch_user() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO sync.changefeed (table_name, row_id, seq)
    VALUES ('users', COALESCE(NEW.user_id, OLD.user_id)::text,
            sync.next_changefeed_seq())
    ON CONFLICT (table_name, row_id) DO UPDATE SET seq = EXCLUDED.seq;
    RETURN COALESCE(NEW, OLD);
END;
$$;

COMMENT ON FUNCTION sync.touch_user() IS
    'Trigger function: al cambiar access.user_roles (INSERT/UPDATE/DELETE) republica la fila del usuario en el changefeed, porque el POS recibe el RBAC como snapshot embebido en users.';


-- Mantiene la proyección inventory.warehouse_stock desde el libro mayor:
-- cada INSERT en stock_movements suma su quantity al saldo (UPSERT). El saldo
-- NUNCA se edita a mano; solo este trigger lo escribe. La vista stock_levels
-- (SUM del ledger) queda como verificación cruzada.
CREATE FUNCTION inventory.apply_stock_movement() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO inventory.warehouse_stock AS ws
        (warehouse_id, product_id, quantity, last_movement_at)
    VALUES (NEW.warehouse_id, NEW.product_id, NEW.quantity, NEW.occurred_at)
    ON CONFLICT (warehouse_id, product_id) DO UPDATE
        SET quantity         = ws.quantity + EXCLUDED.quantity,
            last_movement_at = GREATEST(ws.last_movement_at, EXCLUDED.last_movement_at);
    RETURN NEW;
END;
$$;

COMMENT ON FUNCTION inventory.apply_stock_movement() IS
    'Trigger function: proyecta cada INSERT de stock_movements sobre inventory.warehouse_stock (saldo += quantity). Único escritor legítimo de la proyección; se ata AFTER INSERT a stock_movements.';


-- Guarda genérica de libro mayor: prohíbe UPDATE y DELETE. Se ata a las
-- tablas append-only (stock_movements, cash_movements, payments, sale_items,
-- audit_events…). Corregir = insertar un asiento nuevo, jamás editar.
CREATE FUNCTION public.forbid_change() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION '%.% es libro mayor (solo INSERT): % prohibido; corrige insertando un asiento nuevo',
        TG_TABLE_SCHEMA, TG_TABLE_NAME, TG_OP;
END;
$$;

COMMENT ON FUNCTION public.forbid_change() IS
    'Trigger function guarda: aborta cualquier UPDATE/DELETE sobre tablas append-only (libros mayores). La corrección de un asiento es siempre un asiento nuevo.';


-- Crea por adelantado las particiones mensuales de TODAS las tablas del
-- esquema logs (mes actual + months_ahead siguientes), cada una con su
-- COMMENT. Idempotente: las que ya existen se saltan. La llama init.sql al
-- construir la BD y el janitor diario del server. Nomenclatura: <tabla>_YYYYMM.
CREATE FUNCTION logs.ensure_partitions(months_ahead integer DEFAULT 1) RETURNS integer
LANGUAGE plpgsql AS $$
DECLARE
    log_tables CONSTANT text[] := ARRAY[
        'requests', 'request_queries', 'request_bodies', 'request_headers',
        'request_agents', 'request_errors', 'responses'];
    tbl        text;
    m          integer;
    month_from date;
    part_name  text;
    created    integer := 0;
BEGIN
    FOR m IN 0..months_ahead LOOP
        month_from := (date_trunc('month', now()) + make_interval(months => m))::date;
        FOREACH tbl IN ARRAY log_tables LOOP
            part_name := format('%s_%s', tbl, to_char(month_from, 'YYYYMM'));
            IF to_regclass(format('logs.%I', part_name)) IS NULL THEN
                EXECUTE format(
                    'CREATE TABLE logs.%I PARTITION OF logs.%I FOR VALUES FROM (%L) TO (%L)',
                    part_name, tbl, month_from, (month_from + interval '1 month')::date);
                EXECUTE format(
                    'COMMENT ON TABLE logs.%I IS %L',
                    part_name,
                    format('Partición %s de logs.%s (telemetría del mes; la retención la aplica drop_partitions_older_than con DROP).',
                           to_char(month_from, 'YYYY-MM'), tbl));
                created := created + 1;
            END IF;
        END LOOP;
    END LOOP;
    RETURN created;
END;
$$;

COMMENT ON FUNCTION logs.ensure_partitions(integer) IS
    'Crea (con COMMENT) las particiones mensuales que falten en todas las tablas del esquema logs (mes actual + N siguientes) y devuelve cuántas creó. Idempotente; la llaman init.sql y el janitor diario del server.';


-- Borra las particiones del esquema logs más viejas que la retención pedida.
-- Borrar una partición es O(1) (DROP TABLE), jamás un DELETE masivo. La
-- retención por defecto la define el server (MKPOS_LOGS_RETENTION_MONTHS).
CREATE FUNCTION logs.drop_partitions_older_than(retention_months integer) RETURNS integer
LANGUAGE plpgsql AS $$
DECLARE
    cutoff  date := (date_trunc('month', now()) - make_interval(months => retention_months))::date;
    part    record;
    dropped integer := 0;
BEGIN
    FOR part IN
        SELECT c.relname
        FROM pg_class c
        JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'logs'
          AND c.relispartition
          AND c.relname ~ '_[0-9]{6}$'
          AND to_date(right(c.relname, 6) || '01', 'YYYYMMDD') < cutoff
    LOOP
        EXECUTE format('DROP TABLE logs.%I', part.relname);
        dropped := dropped + 1;
    END LOOP;
    RETURN dropped;
END;
$$;

COMMENT ON FUNCTION logs.drop_partitions_older_than(integer) IS
    'Aplica la retención de la telemetría: DROP de toda partición mensual del esquema logs anterior a (mes actual − retention_months); devuelve cuántas borró. La llama el janitor diario del server.';
