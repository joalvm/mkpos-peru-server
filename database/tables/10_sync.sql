-- =============================================================================
-- tables/10_sync.sql — Infraestructura de sincronización e idempotencia.
-- Las FK viven en tables/99_relations.sql.
-- =============================================================================

CREATE TABLE sync.changefeed (
    table_name text   NOT NULL,
    row_id     text   NOT NULL,
    seq        bigint NOT NULL,

    CONSTRAINT pk_changefeed PRIMARY KEY (table_name, row_id)
);

COMMENT ON TABLE sync.changefeed IS
    'Feed del pull: UNA fila por entidad publicada al POS (tabla + id), cuyo seq se REASIGNA en cada cambio vía los triggers track_change/track_warehouse_stock/touch_user. El seq sale de sync.next_changefeed_seq() (advisory xact lock + secuencia): su orden ES el orden de commit, así el cursor de una terminal jamás se salta un commit tardío. El pull lee WHERE seq > $cursor ORDER BY seq LIMIT $n (límite GLOBAL, nunca por tabla) y une el estado actual de cada fila. Sin tombstones: las bajas son soft delete que viajan como filas con is_active = false. SOLO la escriben los triggers.';
COMMENT ON COLUMN sync.changefeed.table_name IS 'Tabla publicada (sin esquema: business_settings, branches, warehouses, users, product_categories, brands, products, product_presentations, product_barcodes, customers, warehouse_stock).';
COMMENT ON COLUMN sync.changefeed.row_id IS 'Identidad de la fila como texto: el uuid para tablas con PK id; "warehouse_id:product_id" para warehouse_stock.';
COMMENT ON COLUMN sync.changefeed.seq IS 'Posición en el reloj lógico global (único, orden de commit). Cambiar la fila lo reasigna: una entidad aparece una sola vez en el feed, siempre en su posición más reciente.';


CREATE TABLE sync.server_state (
    id               boolean     NOT NULL DEFAULT true,
    epoch            uuid        NOT NULL,
    epoch_rotated_at timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT pk_server_state PRIMARY KEY (id),
    CONSTRAINT ck_server_state__singleton CHECK (id = true)
);

COMMENT ON TABLE sync.server_state IS
    'Singleton (id true + CHECK, sembrado por seeds/system.sql): identidad de la línea temporal de esta BD. Restaurar un backup OBLIGA a rotar epoch (runbook de producción): los cursores y dedups de las terminales dejan de ser válidos contra una BD retrocedida. Toda respuesta de sync incluye server_epoch; un POS que ve un epoch distinto del suyo entra en reconciliación (re-pull desde cursor 0 + re-push del outbox retenido).';
COMMENT ON COLUMN sync.server_state.id IS 'Siempre true: PK del singleton; el CHECK impide una segunda fila.';
COMMENT ON COLUMN sync.server_state.epoch IS 'Identificador (uuid) de la línea temporal vigente del servidor; cambia SOLO al restaurar un backup o reconstruir la BD.';
COMMENT ON COLUMN sync.server_state.epoch_rotated_at IS 'Momento de la última rotación de epoch; auditoría de restauraciones.';


CREATE TABLE sync.sync_ingest_log (
    id             uuid        NOT NULL DEFAULT uuidv7(),
    terminal_id    uuid        NOT NULL,
    event_id       uuid        NOT NULL,
    event_type     text        NOT NULL,
    payload_sha256 text        NOT NULL,
    status         text        NOT NULL DEFAULT 'APLICADO',
    received_at    timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT pk_sync_ingest_log PRIMARY KEY (id),
    CONSTRAINT ck_sync_ingest_log__status CHECK (status IN ('APLICADO', 'ANULADO'))
);

COMMENT ON TABLE sync.sync_ingest_log IS
    'Dedup de negocio del push (NO es telemetría: logs.* es otra cosa y este registro jamás se descarta). La terminal reenvía hasta recibir ack; la dedup es EXACTA: mismo event_id + mismo payload_sha256 = ack duplicate sin re-aplicar; mismo event_id con hash DISTINTO = EVENT_CONFLICT (jamás ack — un id no se recicla con otro contenido). status ANULADO = tombstone de un evento venenoso anulado por un operador con sync.manage: el id queda quemado para siempre (la corrección es una operación NUEVA con UUID nuevo) y la anulación queda además en access.audit_events. Append-only (trigger forbid_change).';
COMMENT ON COLUMN sync.sync_ingest_log.id IS 'Identificador único (UUIDv7).';
COMMENT ON COLUMN sync.sync_ingest_log.terminal_id IS 'Terminal que envió el evento.';
COMMENT ON COLUMN sync.sync_ingest_log.event_id IS 'Identificador del evento generado por la terminal (UUIDv7, viene del outbox local); único global — es la clave de deduplicación.';
COMMENT ON COLUMN sync.sync_ingest_log.event_type IS 'Tipo de evento (p. ej. sale.created, cash_session.closed); auditoría y depuración.';
COMMENT ON COLUMN sync.sync_ingest_log.payload_sha256 IS 'SHA-256 del payload canónico del evento: hace la dedup exacta (mismo id + hash distinto = EVENT_CONFLICT). Nunca se guarda el payload en sí aquí.';
COMMENT ON COLUMN sync.sync_ingest_log.status IS 'APLICADO = el evento se aplicó a las tablas de negocio. ANULADO = tombstone: el evento fue anulado sin aplicarse y su id quedó quemado.';
COMMENT ON COLUMN sync.sync_ingest_log.received_at IS 'Momento en que el servidor registró el evento (aplicado o anulado).';


CREATE TABLE sync.ingest_failures (
    id             uuid        NOT NULL DEFAULT uuidv7(),
    terminal_id    uuid        NOT NULL,
    event_id       uuid        NULL,
    event_type     text        NULL,
    code           text        NOT NULL,
    detail         text        NULL,
    payload_sha256 text        NULL,
    received_at    timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT pk_ingest_failures PRIMARY KEY (id)
);

COMMENT ON TABLE sync.ingest_failures IS
    'Rechazos del push, SIN payload (nada sensible ni voluminoso): fuente durable del monitoreo de sync y del reporte diario de salud. Cada rechazo que el server devuelve a una terminal (error o conflicto) se registra aquí aunque la telemetría logs.* se descarte. SIN FK a propósito (el registro sobrevive a todo); append-only (trigger forbid_change).';
COMMENT ON COLUMN sync.ingest_failures.id IS 'Identificador único (UUIDv7).';
COMMENT ON COLUMN sync.ingest_failures.terminal_id IS 'Terminal cuyo evento fue rechazado (sin FK: es un registro forense).';
COMMENT ON COLUMN sync.ingest_failures.event_id IS 'Id del evento rechazado; NULL si el sobre era tan inválido que ni id traía.';
COMMENT ON COLUMN sync.ingest_failures.event_type IS 'Tipo declarado del evento; NULL si no se pudo leer.';
COMMENT ON COLUMN sync.ingest_failures.code IS 'Código estable del rechazo (VALIDATION_FAILED, EVENT_CONFLICT, UNKNOWN_EVENT_TYPE, FK_NOT_FOUND…): el vocabulario vive en docs/plans/INDEX.md.';
COMMENT ON COLUMN sync.ingest_failures.detail IS 'Descripción humana del rechazo (sin datos sensibles).';
COMMENT ON COLUMN sync.ingest_failures.payload_sha256 IS 'Hash del payload rechazado, para correlacionar reintentos; el payload en sí jamás se guarda.';
COMMENT ON COLUMN sync.ingest_failures.received_at IS 'Momento del rechazo.';


CREATE TABLE sync.idempotency_keys (
    key             text        NOT NULL,
    user_id         uuid        NOT NULL,
    endpoint        text        NOT NULL,
    response_status integer     NOT NULL,
    response_body   jsonb       NULL,
    created_at      timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT pk_idempotency_keys PRIMARY KEY (key, user_id)
);

COMMENT ON TABLE sync.idempotency_keys IS
    'Idempotencia de las mutaciones admin sensibles (crear compra, receive, ajuste de stock, apply de conteo, resets de credenciales): esos endpoints EXIGEN header Idempotency-Key; la primera ejecución guarda aquí su respuesta y todo reintento con la misma clave (doble clic, timeout reintentado) devuelve LA MISMA respuesta sin re-ejecutar. Clave por usuario (PK compuesta). TTL 24 h: un janitor borra filas viejas (por eso esta tabla sí admite DELETE). Sin FK a propósito: es un caché durable, no dominio.';
COMMENT ON COLUMN sync.idempotency_keys.key IS 'Valor del header Idempotency-Key generado por el cliente (uuid recomendado).';
COMMENT ON COLUMN sync.idempotency_keys.user_id IS 'Usuario que ejecutó la mutación; la clave es privada por usuario.';
COMMENT ON COLUMN sync.idempotency_keys.endpoint IS 'Método + ruta de la mutación original; un reintento con la misma clave sobre OTRO endpoint es error (IDEMPOTENCY_MISMATCH).';
COMMENT ON COLUMN sync.idempotency_keys.response_status IS 'Status HTTP de la respuesta original que se re-entrega.';
COMMENT ON COLUMN sync.idempotency_keys.response_body IS 'Cuerpo de la respuesta original que se re-entrega; NULL si fue vacío.';
COMMENT ON COLUMN sync.idempotency_keys.created_at IS 'Momento de la primera ejecución; base del TTL de 24 h.';
