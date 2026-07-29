-- =============================================================================
-- tables/07_inventory.sql — Inventario: kardex (ledger), proyección de stock
-- y conteos físicos.
-- El stock NUNCA es un saldo editable: el ledger stock_movements es la verdad;
-- inventory.warehouse_stock es su PROYECCIÓN mantenida por trigger (lectura
-- O(1) y publicación al POS); la vista stock_levels (SUM del ledger) es la
-- verificación cruzada. Las FK viven en tables/99_relations.sql.
-- =============================================================================

CREATE TABLE inventory.stock_movements (
    id                      uuid          NOT NULL DEFAULT uuidv7(),
    warehouse_id            uuid          NOT NULL,
    product_id              uuid          NOT NULL,
    type                    inventory.movement_type NOT NULL,
    quantity                bigint        NOT NULL,
    sale_item_id            uuid          NULL,
    purchase_item_id        uuid          NULL,
    inventory_count_item_id uuid          NULL,
    corrects_movement_id    uuid          NULL,
    user_id                 uuid          NOT NULL,
    reason                  text          NULL,
    occurred_at             timestamptz   NOT NULL,
    created_at              timestamptz   NOT NULL DEFAULT now(),

    CONSTRAINT pk_stock_movements PRIMARY KEY (id),
    CONSTRAINT ck_stock_movements__sign_by_type CHECK (
        (type IN ('VENTA', 'MERMA') AND quantity < 0)
        OR (type IN ('ANULACION_VENTA', 'COMPRA') AND quantity > 0)
        OR (type = 'AJUSTE' AND quantity <> 0)
    ),
    CONSTRAINT ck_stock_movements__reason_required CHECK (
        type NOT IN ('AJUSTE', 'MERMA') OR reason IS NOT NULL
    ),
    CONSTRAINT ck_stock_movements__source_reference CHECK (
        (type IN ('VENTA', 'ANULACION_VENTA')
            AND sale_item_id IS NOT NULL AND purchase_item_id IS NULL AND inventory_count_item_id IS NULL)
        OR (type = 'COMPRA'
            AND purchase_item_id IS NOT NULL AND sale_item_id IS NULL AND inventory_count_item_id IS NULL)
        OR (type = 'MERMA'
            AND sale_item_id IS NULL AND purchase_item_id IS NULL AND inventory_count_item_id IS NULL)
        OR (type = 'AJUSTE'
            AND sale_item_id IS NULL AND purchase_item_id IS NULL)
    ),
    CONSTRAINT ck_stock_movements__corrects_only_adjustment CHECK (
        corrects_movement_id IS NULL OR type = 'AJUSTE'
    )
);

COMMENT ON TABLE inventory.stock_movements IS
    'Libro mayor de inventario (kardex), append-only (trigger forbid_change). Las cantidades van SIEMPRE como ENTEROS en la unidad base del producto (vender un six-pack registra −6; vender 0.625 "Kilo" registra −625 G). El stock actual vive en la proyección warehouse_stock (mantenida por trigger); la vista stock_levels lo verifica. Los errores se corrigen con un movimiento AJUSTE (manual, de conteo físico, o correctivo vía corrects_movement_id). Traslados entre almacenes: futuros movement_type TRASLADO_* (ADD VALUE), no UPDATE.';
COMMENT ON COLUMN inventory.stock_movements.id IS 'Identificador único (UUIDv7); lo genera la terminal cuando el movimiento nace offline (VENTA, ANULACION_VENTA, ajustes del POS).';
COMMENT ON COLUMN inventory.stock_movements.warehouse_id IS 'Almacén cuyo stock afecta el movimiento. En ventas es el almacén asignado a la sucursal (branches.warehouse_id) al momento del hecho: el POS lo resuelve de su configuración sincronizada.';
COMMENT ON COLUMN inventory.stock_movements.product_id IS 'Producto afectado.';
COMMENT ON COLUMN inventory.stock_movements.type IS 'Naturaleza del movimiento; determina el signo permitido de quantity (CHECK).';
COMMENT ON COLUMN inventory.stock_movements.quantity IS 'Delta de stock con signo, ENTERO en la UNIDAD BASE del producto: negativo saca (VENTA = cantidad × factor de la presentación, MERMA), positivo ingresa (COMPRA, ANULACION_VENTA), AJUSTE lleva el signo de la corrección.';
COMMENT ON COLUMN inventory.stock_movements.sale_item_id IS 'Línea de venta que originó el movimiento (obligatoria en VENTA y ANULACION_VENTA); trazabilidad completa. Índices únicos parciales impiden duplicar el movimiento de una misma línea (idempotencia semántica).';
COMMENT ON COLUMN inventory.stock_movements.purchase_item_id IS 'Línea de compra que originó el movimiento (obligatoria en COMPRA); trazabilidad completa. Único parcial: una compra no ingresa stock dos veces.';
COMMENT ON COLUMN inventory.stock_movements.inventory_count_item_id IS 'Línea del conteo físico que originó este AJUSTE; NULL en ajustes manuales y en el resto de tipos (CHECK). Único parcial: un conteo no ajusta dos veces.';
COMMENT ON COLUMN inventory.stock_movements.corrects_movement_id IS 'Movimiento que este AJUSTE corrige (p. ej. deshacer una MERMA registrada por error); solo en AJUSTE (CHECK). Único parcial: un movimiento se corrige a lo sumo una vez — imposible revertirlo dos veces.';
COMMENT ON COLUMN inventory.stock_movements.user_id IS 'Usuario responsable: el cajero de la venta o quien registró el ajuste/merma/compra/conteo.';
COMMENT ON COLUMN inventory.stock_movements.reason IS 'Motivo del movimiento; obligatorio en AJUSTE y MERMA (p. ej. "conteo mensual", "vencido").';
COMMENT ON COLUMN inventory.stock_movements.occurred_at IS 'Momento real del movimiento según su origen (reloj de la terminal si nació offline); el kardex ordena por (occurred_at, id) — id desempata y da orden total estable. created_at solo dice cuándo lo insertó el servidor.';
COMMENT ON COLUMN inventory.stock_movements.created_at IS 'Fecha de inserción del registro en el servidor.';


CREATE TABLE inventory.warehouse_stock (
    warehouse_id     uuid        NOT NULL,
    product_id       uuid        NOT NULL,
    quantity         bigint      NOT NULL,
    last_movement_at timestamptz NOT NULL,
    updated_at       timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT pk_warehouse_stock PRIMARY KEY (warehouse_id, product_id)
);

COMMENT ON TABLE inventory.warehouse_stock IS
    'PROYECCIÓN del stock actual por (almacén, producto), en unidad base ENTERA. La mantiene exclusivamente el trigger inventory.apply_stock_movement en cada INSERT del ledger (infraestructura, no negocio): NADIE la escribe a mano — en producción los roles de aplicación solo tienen SELECT sobre ella. Es la lectura O(1) de stock/alertas y la fila que baja al POS por el changefeed (el POS la aplica a local_stock solo con outbox drenado). La vista stock_levels (SUM del ledger) debe coincidir siempre: los tests comparan ambas y cualquier diferencia es bug.';
COMMENT ON COLUMN inventory.warehouse_stock.warehouse_id IS 'Almacén del saldo.';
COMMENT ON COLUMN inventory.warehouse_stock.product_id IS 'Producto del saldo.';
COMMENT ON COLUMN inventory.warehouse_stock.quantity IS 'Existencia actual en unidad base ENTERA; puede ser negativa si hubo ventas sin registrar compras (se corrige con AJUSTE tras conteo físico, jamás editando este número).';
COMMENT ON COLUMN inventory.warehouse_stock.last_movement_at IS 'occurred_at del movimiento más reciente proyectado (máximo visto, no el último insertado: los eventos offline llegan desordenados).';
COMMENT ON COLUMN inventory.warehouse_stock.updated_at IS 'Fecha de última actualización de la proyección (mantenida por trigger).';


CREATE TABLE inventory.inventory_counts (
    id           uuid                   NOT NULL DEFAULT uuidv7(),
    warehouse_id uuid                   NOT NULL,
    status       inventory.inventory_count_status NOT NULL DEFAULT 'EN_CURSO',
    note         text                   NULL,
    created_by   uuid                   NOT NULL,
    applied_by   uuid                   NULL,
    applied_at   timestamptz            NULL,
    cancelled_by uuid                   NULL,
    cancelled_at timestamptz            NULL,
    created_at   timestamptz            NOT NULL DEFAULT now(),
    updated_at   timestamptz            NOT NULL DEFAULT now(),

    CONSTRAINT pk_inventory_counts PRIMARY KEY (id),
    CONSTRAINT ck_inventory_counts__status_coherence CHECK (
        (status = 'EN_CURSO' AND applied_at IS NULL AND applied_by IS NULL
            AND cancelled_at IS NULL AND cancelled_by IS NULL)
        OR (status = 'APLICADO' AND applied_at IS NOT NULL AND applied_by IS NOT NULL
            AND cancelled_at IS NULL AND cancelled_by IS NULL)
        OR (status = 'CANCELADO' AND cancelled_at IS NOT NULL AND cancelled_by IS NOT NULL
            AND applied_at IS NULL AND applied_by IS NULL)
    )
);

COMMENT ON TABLE inventory.inventory_counts IS
    'Conteos físicos de inventario (inventariado) por almacén. Proceso: se abre EN_CURSO, se registran las cantidades contadas (inventory_count_items) y se APLICA con CORTE OPERATIVO: el server exige el almacén quieto — ninguna terminal de las sucursales que usan ese almacén con caja abierta ni backlog de sync (lo valida contra el heartbeat) — porque un conteo compara dos números que deben referirse al MISMO instante (práctica real: se cuenta con la tienda cerrada). Al aplicar, en UNA transacción: recalcula expected_qty de cada línea contra la proyección congelada por el corte, genera un stock_movement AJUSTE por cada diferencia (delta 0 = sin movimiento) y pasa a APLICADO. También es el mecanismo de carga de inventario inicial de un almacén nuevo (esperado 0, contado = lo que hay). Tras APLICADO/CANCELADO el conteo y sus líneas son INMUTABLES (trigger guarda): la evidencia de un AJUSTE emitido no se reescribe. A lo sumo un conteo EN_CURSO por almacén (índice parcial).';
COMMENT ON COLUMN inventory.inventory_counts.id IS 'Identificador único (UUIDv7).';
COMMENT ON COLUMN inventory.inventory_counts.warehouse_id IS 'Almacén que se está contando.';
COMMENT ON COLUMN inventory.inventory_counts.status IS 'Ciclo de vida: EN_CURSO → APLICADO (genera AJUSTEs) | CANCELADO (no toca stock). CHECK de coherencia con fechas/usuarios; transición vigilada por trigger.';
COMMENT ON COLUMN inventory.inventory_counts.note IS 'Observación libre del conteo (p. ej. "conteo mensual julio", motivo de la cancelación).';
COMMENT ON COLUMN inventory.inventory_counts.created_by IS 'Usuario que abrió el conteo.';
COMMENT ON COLUMN inventory.inventory_counts.applied_by IS 'Usuario que aplicó el conteo; NULL mientras no se aplique.';
COMMENT ON COLUMN inventory.inventory_counts.applied_at IS 'Momento de aplicación (los AJUSTE llevan este instante como occurred_at); NULL mientras no se aplique.';
COMMENT ON COLUMN inventory.inventory_counts.cancelled_by IS 'Usuario que canceló el conteo; NULL si no fue cancelado.';
COMMENT ON COLUMN inventory.inventory_counts.cancelled_at IS 'Momento de cancelación; NULL si no fue cancelado.';
COMMENT ON COLUMN inventory.inventory_counts.created_at IS 'Fecha de creación del registro.';
COMMENT ON COLUMN inventory.inventory_counts.updated_at IS 'Fecha de última modificación (mantenida por trigger).';


CREATE TABLE inventory.inventory_count_items (
    id                 uuid          NOT NULL DEFAULT uuidv7(),
    inventory_count_id uuid          NOT NULL,
    product_id         uuid          NOT NULL,
    expected_qty       bigint        NOT NULL,
    counted_qty        bigint        NOT NULL,
    note               text          NULL,
    created_at         timestamptz   NOT NULL DEFAULT now(),

    CONSTRAINT pk_inventory_count_items PRIMARY KEY (id),
    CONSTRAINT ck_inventory_count_items__counted_non_negative CHECK (counted_qty >= 0)
);

COMMENT ON TABLE inventory.inventory_count_items IS
    'Líneas de un conteo físico: qué se esperaba vs qué se contó, por producto, en unidad base ENTERA. La diferencia (contado − esperado) es el AJUSTE que se genera al aplicar; el snapshot final de expected_qty deja auditable contra qué stock se comparó. Mutables solo mientras el conteo está EN_CURSO (trigger guarda).';
COMMENT ON COLUMN inventory.inventory_count_items.id IS 'Identificador único (UUIDv7).';
COMMENT ON COLUMN inventory.inventory_count_items.inventory_count_id IS 'Conteo al que pertenece la línea.';
COMMENT ON COLUMN inventory.inventory_count_items.product_id IS 'Producto contado; único por conteo (índice ux).';
COMMENT ON COLUMN inventory.inventory_count_items.expected_qty IS 'Stock esperado según la proyección (unidad base entera). Al registrar la línea es INFORMATIVO (lo que decía el sistema al contar); al APLICAR se RECALCULA dentro de la transacción contra la proyección congelada por el corte — el AJUSTE se genera contra este valor final. Puede ser negativo si el ledger estaba descuadrado.';
COMMENT ON COLUMN inventory.inventory_count_items.counted_qty IS 'Cantidad física contada (unidad base entera); nunca negativa (CHECK).';
COMMENT ON COLUMN inventory.inventory_count_items.note IS 'Observación de la línea (p. ej. "cajas mojadas al fondo"); opcional.';
COMMENT ON COLUMN inventory.inventory_count_items.created_at IS 'Fecha de creación del registro.';
