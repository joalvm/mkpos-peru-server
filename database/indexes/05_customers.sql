-- =============================================================================
-- indexes/05_customers.sql — Índices de clientes.
-- =============================================================================

CREATE UNIQUE INDEX ux_customers__doc ON customers.customers (doc_type, doc_number);
COMMENT ON INDEX customers.ux_customers__doc IS 'Un documento identifica a un solo cliente; llave del resolve-or-create del POS.';
