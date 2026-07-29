-- =============================================================================
-- sequences.sql — Secuencias globales.
-- =============================================================================

-- Reloj lógico global de sincronización: alimenta sync.changefeed.seq.
-- NUNCA se usa con nextval() directo: siempre vía sync.next_changefeed_seq()
-- (functions.sql), que toma un advisory lock transaccional para que el orden
-- de los seq entregados sea el orden de commit. El pull de las terminales lee
-- el changefeed con cursor: "WHERE seq > $cursor ORDER BY seq".
CREATE SEQUENCE sync.changefeed_seq AS bigint;

COMMENT ON SEQUENCE sync.changefeed_seq IS
    'Reloj lógico global de sincronización: alimenta sync.changefeed.seq exclusivamente vía sync.next_changefeed_seq() (advisory lock transaccional ⇒ los seq quedan en orden de commit; jamás nextval() directo).';
