-- =============================================================================
-- tables/02_access.sql — Identidad y acceso (usuarios, RBAC, sesiones, auditoría).
-- Las FK viven en tables/99_relations.sql.
-- =============================================================================

CREATE TABLE access.users (
    id            uuid        NOT NULL DEFAULT uuidv7(),
    full_name     text        NOT NULL,
    doc_number    text        NULL,
    username      text        NOT NULL,
    email         text        NULL,
    phone         text        NULL,
    password_hash text        NULL,
    pin_hash      text        NULL,
    auth_version  integer     NOT NULL DEFAULT 1,
    is_active     boolean     NOT NULL DEFAULT true,
    created_at    timestamptz NOT NULL DEFAULT now(),
    updated_at    timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT pk_users PRIMARY KEY (id),
    CONSTRAINT ck_users__doc_number_format CHECK (doc_number IS NULL OR doc_number ~ '^[0-9]{8}$'),
    CONSTRAINT ck_users__auth_version_positive CHECK (auth_version >= 1)
);

COMMENT ON TABLE access.users IS
    'Personas que usan el sistema: dueña y empleados. Qué puede hacer cada uno lo define user_roles (RBAC), no esta tabla. Publicada al POS vía changefeed (solo nombre, username y pin_hash: sin password_hash ni PII).';
COMMENT ON COLUMN access.users.id IS 'Identificador único (UUIDv7).';
COMMENT ON COLUMN access.users.full_name IS 'Nombre completo de la persona, como aparece en tickets y reportes.';
COMMENT ON COLUMN access.users.doc_number IS 'DNI de la persona (8 dígitos); opcional, para planilla/identificación interna. No baja al POS.';
COMMENT ON COLUMN access.users.username IS 'Nombre de usuario para iniciar sesión (único, sin distinción de mayúsculas — ver índice ux_users__username). El login es SIEMPRE por username; el email no sirve para entrar.';
COMMENT ON COLUMN access.users.email IS 'Correo electrónico; opcional (no todos los empleados tienen). Único cuando existe. Solo contacto: no es credencial.';
COMMENT ON COLUMN access.users.phone IS 'Celular de contacto; opcional.';
COMMENT ON COLUMN access.users.password_hash IS 'Hash argon2id de la contraseña para web/móvil; NULL si la persona solo opera el POS con PIN. Nunca se guarda en claro y JAMÁS baja al POS.';
COMMENT ON COLUMN access.users.pin_hash IS 'Hash argon2id del PIN corto para el POS; se sincroniza a las terminales para login offline. NULL si no opera el POS.';
COMMENT ON COLUMN access.users.auth_version IS 'Versión de credenciales del usuario. Sube en cambio/reset de contraseña y en desactivación; RequireUser la compara contra el claim del access JWT en CADA request (ya consulta la BD por permisos), así un JWT emitido antes del cambio muere al instante sin esperar su expiración.';
COMMENT ON COLUMN access.users.is_active IS 'false = ya no trabaja aquí; conserva historial de sus ventas (soft delete). Desactivar también sube auth_version y revoca todas las familias de refresh.';
COMMENT ON COLUMN access.users.created_at IS 'Fecha de creación del registro.';
COMMENT ON COLUMN access.users.updated_at IS 'Fecha de última modificación (mantenida por trigger).';


CREATE TABLE access.roles (
    id          uuid        NOT NULL DEFAULT uuidv7(),
    code        text        NOT NULL,
    name        text        NOT NULL,
    description text        NULL,
    is_system   boolean     NOT NULL DEFAULT false,
    created_at  timestamptz NOT NULL DEFAULT now(),
    updated_at  timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT pk_roles PRIMARY KEY (id)
);

COMMENT ON TABLE access.roles IS
    'Roles del RBAC. Semilla del sistema: PROPIETARIO, ENCARGADO, CAJERO (códigos en español, regla del proyecto). La dueña puede crear roles propios. Viaja al POS como parte del snapshot RBAC de cada pull (no usa changefeed).';
COMMENT ON COLUMN access.roles.id IS 'Identificador único (UUIDv7).';
COMMENT ON COLUMN access.roles.code IS 'Código estable del rol, en español y mayúsculas ASCII (PROPIETARIO, ENCARGADO, CAJERO); único, referenciado por código en la lógica.';
COMMENT ON COLUMN access.roles.name IS 'Nombre del rol para mostrar en la interfaz.';
COMMENT ON COLUMN access.roles.description IS 'Descripción de qué hace este rol; opcional.';
COMMENT ON COLUMN access.roles.is_system IS 'true = rol sembrado por el sistema: no se puede eliminar ni renombrar desde la interfaz, y seeds/system.sql impone sus permisos como estado deseado (otorga los que falten y revoca los que sobren).';
COMMENT ON COLUMN access.roles.created_at IS 'Fecha de creación del registro.';
COMMENT ON COLUMN access.roles.updated_at IS 'Fecha de última modificación (mantenida por trigger).';


CREATE TABLE access.permissions (
    id          uuid        NOT NULL DEFAULT uuidv7(),
    code        text        NOT NULL,
    description text        NOT NULL,
    created_at  timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT pk_permissions PRIMARY KEY (id)
);

COMMENT ON TABLE access.permissions IS
    'Catálogo de permisos del RBAC, sembrado por seeds/system.sql. Los códigos son identificadores técnicos ligados a endpoints, por eso van en inglés (sales.create), a diferencia de los enums de negocio. Parte del snapshot RBAC de cada pull.';
COMMENT ON COLUMN access.permissions.id IS 'Identificador único (UUIDv7).';
COMMENT ON COLUMN access.permissions.code IS 'Código estable del permiso en formato recurso.accion (p. ej. sales.create, cash.open); único.';
COMMENT ON COLUMN access.permissions.description IS 'Descripción en español de qué autoriza este permiso.';
COMMENT ON COLUMN access.permissions.created_at IS 'Fecha de creación del registro.';


CREATE TABLE access.role_permissions (
    role_id       uuid        NOT NULL,
    permission_id uuid        NOT NULL,
    created_at    timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT pk_role_permissions PRIMARY KEY (role_id, permission_id)
);

COMMENT ON TABLE access.role_permissions IS
    'Permisos otorgados a cada rol (N:M). Al POS se le envía siempre el snapshot completo del RBAC en cada pull (tablas mínimas; reemplazo atómico local — evita tombstones al revocar).';
COMMENT ON COLUMN access.role_permissions.role_id IS 'Rol que recibe el permiso.';
COMMENT ON COLUMN access.role_permissions.permission_id IS 'Permiso otorgado.';
COMMENT ON COLUMN access.role_permissions.created_at IS 'Fecha en que se otorgó el permiso.';


CREATE TABLE access.user_roles (
    id         uuid        NOT NULL DEFAULT uuidv7(),
    user_id    uuid        NOT NULL,
    role_id    uuid        NOT NULL,
    branch_id  uuid        NULL,
    created_at timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT pk_user_roles PRIMARY KEY (id)
);

COMMENT ON TABLE access.user_roles IS
    'Asignación de roles a usuarios, con alcance opcional por sucursal. Una persona puede ser ENCARGADO en una tienda y CAJERO en otra. Todo cambio aquí además "toca" la fila del usuario en el changefeed (trigger sync.touch_user): el POS recibe al usuario junto con su RBAC nuevo.';
COMMENT ON COLUMN access.user_roles.id IS 'Identificador único (UUIDv7); PK subrogada porque branch_id nullable no puede formar parte de una PK compuesta.';
COMMENT ON COLUMN access.user_roles.user_id IS 'Usuario que recibe el rol.';
COMMENT ON COLUMN access.user_roles.role_id IS 'Rol asignado.';
COMMENT ON COLUMN access.user_roles.branch_id IS 'Sucursal donde aplica el rol; NULL = aplica en todas las sucursales (típico para PROPIETARIO).';
COMMENT ON COLUMN access.user_roles.created_at IS 'Fecha de la asignación.';


CREATE TABLE access.refresh_tokens (
    id             uuid        NOT NULL DEFAULT uuidv7(),
    user_id        uuid        NOT NULL,
    family_id      uuid        NOT NULL,
    token_hash     text        NOT NULL,
    expires_at     timestamptz NOT NULL,
    revoked_at     timestamptz NULL,
    rotated_at     timestamptz NULL,
    replaced_by_id uuid        NULL,
    user_agent     text        NULL,
    created_ip     inet        NULL,
    created_at     timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT pk_refresh_tokens PRIMARY KEY (id),
    CONSTRAINT ck_refresh_tokens__expires_after_created CHECK (expires_at > created_at)
);

COMMENT ON TABLE access.refresh_tokens IS
    'Refresh tokens rotativos de las sesiones web/móvil (humanos; las terminales usan client_credentials). Cada login abre una FAMILIA (family_id); rotar conserva la familia. La rotación es CAS sobre rotated_at: el primer refresh gana; un segundo intento dentro de la gracia de 30 s recibe REFRESH_RACE (409) sin castigo (carrera de pestañas/reintentos), y un reuso FUERA de la gracia se trata como robo: se revoca la familia completa y se registra en audit_events. Transporte por cliente: web = SOLO cookie httpOnly; native = SOLO body (SecureStore).';
COMMENT ON COLUMN access.refresh_tokens.id IS 'Identificador único (UUIDv7).';
COMMENT ON COLUMN access.refresh_tokens.user_id IS 'Usuario dueño de la sesión.';
COMMENT ON COLUMN access.refresh_tokens.family_id IS 'Familia de rotación: un uuid por login, heredado por cada token que rota. Detección de robo y logout revocan por familia (todas las filas con este family_id).';
COMMENT ON COLUMN access.refresh_tokens.token_hash IS 'Hash SHA-256 del refresh token; el token en claro solo lo tiene el cliente. Único.';
COMMENT ON COLUMN access.refresh_tokens.expires_at IS 'Fecha de expiración absoluta del token (~30 días).';
COMMENT ON COLUMN access.refresh_tokens.revoked_at IS 'Momento en que se revocó (rotación consumada, logout o robo detectado); NULL = vigente.';
COMMENT ON COLUMN access.refresh_tokens.rotated_at IS 'Momento en que este token rotó (CAS: UPDATE ... WHERE rotated_at IS NULL decide al ganador). Reusos dentro de los 30 s siguientes = REFRESH_RACE benigno; después = robo (revocar familia).';
COMMENT ON COLUMN access.refresh_tokens.replaced_by_id IS 'Token que lo reemplazó al rotar; forma la cadena de rotación. FK con ON DELETE SET NULL (excepción documentada a RESTRICT: permite depurar tokens viejos sin romper la cadena).';
COMMENT ON COLUMN access.refresh_tokens.user_agent IS 'User-Agent del cliente al crear la sesión; para que el usuario reconozca sus sesiones.';
COMMENT ON COLUMN access.refresh_tokens.created_ip IS 'IP desde la que se creó la sesión; auditoría.';
COMMENT ON COLUMN access.refresh_tokens.created_at IS 'Fecha de emisión del token.';


CREATE TABLE access.audit_events (
    id            uuid        NOT NULL DEFAULT uuidv7(),
    actor_user_id uuid        NULL,
    subject_type  text        NOT NULL,
    subject_id    text        NULL,
    action        text        NOT NULL,
    data          jsonb       NULL,
    created_at    timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT pk_audit_events PRIMARY KEY (id)
);

COMMENT ON TABLE access.audit_events IS
    'Auditoría durable de acciones privilegiadas (resets, revocaciones, cambios de rol, rotación de epoch, anulación de eventos de sync). Se escribe EN LA MISMA transacción del hecho: si el hecho commitea, su rastro también (la telemetría logs.* es best-effort y puede descartar; esto jamás). SIN FK a propósito: el registro sobrevive a cualquier borrado. Append-only (trigger forbid_change).';
COMMENT ON COLUMN access.audit_events.id IS 'Identificador único (UUIDv7, ordenable por tiempo).';
COMMENT ON COLUMN access.audit_events.actor_user_id IS 'Usuario que ejecutó la acción; NULL si la ejecutó el sistema (janitor, arranque). Sin FK: la fila sobrevive al usuario.';
COMMENT ON COLUMN access.audit_events.subject_type IS 'Tipo de entidad afectada (user, terminal, role, refresh_family, server_state, outbox_event…); minúsculas, vocabulario del código Go.';
COMMENT ON COLUMN access.audit_events.subject_id IS 'Identificador de la entidad afectada, como texto (uuid u otro); NULL si no aplica.';
COMMENT ON COLUMN access.audit_events.action IS 'Código estable de la acción en mayúsculas (USER_RESET, USER_DEACTIVATED, TERMINAL_REVOKED, TERMINAL_ROTATED, ROLE_CHANGED, REFRESH_FAMILY_REVOKED, EPOCH_ROTATED, SYNC_EVENT_ANNULLED…). Identificador técnico, no enum de negocio.';
COMMENT ON COLUMN access.audit_events.data IS 'Contexto adicional del hecho en JSON (qué cambió, desde qué IP, motivo). PROHIBIDO guardar secretos o hashes de credenciales aquí.';
COMMENT ON COLUMN access.audit_events.created_at IS 'Momento del hecho (= momento del commit de su transacción).';
