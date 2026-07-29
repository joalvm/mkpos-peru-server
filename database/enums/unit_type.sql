-- Unidad BASE de un producto: la unidad MÍNIMA E INDIVISIBLE en la que se
-- lleva el stock y se expresan los movimientos del kardex (siempre entero
-- bigint, sin decimales). Cómo se vende o compra (unidad suelta, six-pack,
-- Kilo, Docena, Saco 50 kg) NO va aquí: eso son product_presentations con su
-- factor ENTERO de conversión a esta unidad base — Kilo = 1000 G,
-- Litro = 1000 ML, Metro = 100 CM, Docena = 12 UNIDAD, Saco 50 kg = 50000 G.
-- No existen KG/L/M como unidad base: serían múltiplos de estas y el kardex
-- dejaría de ser entero. Valores en español, mayúsculas ASCII. Enum solo aditivo.
CREATE TYPE catalog.unit_type AS ENUM (
    'UNIDAD',   -- pieza individual indivisible
    'G',        -- gramo (granel pesado: arroz, azúcar, especias)
    'ML',       -- mililitro (líquidos a granel)
    'CM'        -- centímetro (cable, cinta, soga)
);

COMMENT ON TYPE catalog.unit_type IS
    'Unidad base MÍNIMA de stock de un producto; el kardex se lleva en enteros (bigint) de esta unidad. Las formas de venta/compra (Kilo, six-pack, Docena, Saco) son product_presentations con factor entero sobre esta base (Kilo = 1000 G, Metro = 100 CM, Docena = 12 UNIDAD).';
