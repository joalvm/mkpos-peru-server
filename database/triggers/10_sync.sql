-- =============================================================================
-- triggers/10_sync.sql — Triggers de sync: los registros de ingesta son
-- forenses (append-only). changefeed, server_state e idempotency_keys son
-- infraestructura mutable y no llevan guardas.
-- =============================================================================

CREATE TRIGGER trg_sync_ingest_log__forbid_change
    BEFORE UPDATE OR DELETE ON sync.sync_ingest_log
    FOR EACH ROW EXECUTE FUNCTION public.forbid_change();
COMMENT ON TRIGGER trg_sync_ingest_log__forbid_change ON sync.sync_ingest_log IS
    'La dedup del push es forense: un event_id registrado (APLICADO o ANULADO) queda quemado para siempre.';

CREATE TRIGGER trg_ingest_failures__forbid_change
    BEFORE UPDATE OR DELETE ON sync.ingest_failures
    FOR EACH ROW EXECUTE FUNCTION public.forbid_change();
COMMENT ON TRIGGER trg_ingest_failures__forbid_change ON sync.ingest_failures IS
    'El registro de rechazos del push es forense: append-only.';
