-- =============================================================================
-- indexes/10_sync.sql — Índices de sincronización.
-- =============================================================================

CREATE UNIQUE INDEX ux_changefeed__seq ON sync.changefeed (seq);
COMMENT ON INDEX sync.ux_changefeed__seq IS 'El reloj lógico no se repite y es el camino del pull: WHERE seq > $cursor ORDER BY seq LIMIT $n (rango sobre este índice).';

CREATE UNIQUE INDEX ux_sync_ingest_log__event_id ON sync.sync_ingest_log (event_id);
COMMENT ON INDEX sync.ux_sync_ingest_log__event_id IS 'Clave de deduplicación del push idempotente: un event_id se registra UNA sola vez (aplicado o anulado; jamás se recicla).';

CREATE INDEX ix_sync_ingest_log__terminal_received
    ON sync.sync_ingest_log (terminal_id, received_at);
COMMENT ON INDEX sync.ix_sync_ingest_log__terminal_received IS 'Auditoría de ingesta por terminal y fecha; cubre además la FK terminal_id.';

CREATE INDEX ix_ingest_failures__terminal_received
    ON sync.ingest_failures (terminal_id, received_at);
COMMENT ON INDEX sync.ix_ingest_failures__terminal_received IS 'Rechazos de una terminal en orden cronológico (pantalla de salud de sync del panel).';

CREATE INDEX ix_ingest_failures__received_at ON sync.ingest_failures (received_at);
COMMENT ON INDEX sync.ix_ingest_failures__received_at IS 'Monitoreo global por fecha y purga por antigüedad.';

CREATE INDEX ix_idempotency_keys__created_at ON sync.idempotency_keys (created_at);
COMMENT ON INDEX sync.ix_idempotency_keys__created_at IS 'Janitor del TTL de 24 h: DELETE de claves viejas por rango de fecha.';
