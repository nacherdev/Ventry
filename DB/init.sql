-- =============================================================================
--  VENTRY · Control de acceso y salida del alumnado
--  Script DDL completo de creación de la base de datos
-- -----------------------------------------------------------------------------
--  SGBD ........: PostgreSQL 16
--  Equipo ......: Horsitos SL (2º DAW) · Nacher, Julián, José Javier y David
--  Sesión ......: 9 · Diseño y creación de la base de datos
--  Documento ...: DOCS/DB_DESIGN.md
--
--  Uso:
--      psql -U <usuario> -d ventry_db -v ON_ERROR_STOP=1 -f DB/init.sql
--
--  El script es re-lanzable: primero elimina todos los objetos (DROP ... IF
--  EXISTS) y después los vuelve a crear dentro de una única transacción, de
--  modo que o se crea todo o no se crea nada (plan de contingencia RT-01).
-- =============================================================================

\set ON_ERROR_STOP on
SET client_min_messages = warning;

BEGIN;

-- =============================================================================
-- 0. LIMPIEZA (orden inverso de dependencias)
-- =============================================================================
DROP VIEW  IF EXISTS v_observaciones_vigentes CASCADE;
DROP VIEW  IF EXISTS v_alumnos_acceso         CASCADE;

DROP TABLE IF EXISTS emisiones_carnet        CASCADE;
DROP TABLE IF EXISTS registros_auditoria     CASCADE;
DROP TABLE IF EXISTS incidencias_importacion CASCADE;
DROP TABLE IF EXISTS importaciones           CASCADE;
DROP TABLE IF EXISTS movimientos             CASCADE;
DROP TABLE IF EXISTS autorizaciones_salida   CASCADE;
DROP TABLE IF EXISTS observaciones           CASCADE;
DROP TABLE IF EXISTS matriculas              CASCADE;
DROP TABLE IF EXISTS alumnos                 CASCADE;
DROP TABLE IF EXISTS grupos                  CASCADE;
DROP TABLE IF EXISTS cursos_academicos       CASCADE;
DROP TABLE IF EXISTS miembros_direccion      CASCADE;
DROP TABLE IF EXISTS conserjes               CASCADE;
DROP TABLE IF EXISTS administradores         CASCADE;
DROP TABLE IF EXISTS usuarios                CASCADE;
DROP TABLE IF EXISTS system_status           CASCADE;

DROP FUNCTION IF EXISTS fn_bloquear_modificacion() CASCADE;
DROP FUNCTION IF EXISTS fn_set_updated_at()        CASCADE;
DROP FUNCTION IF EXISTS f_unaccent(text)           CASCADE;

DROP TYPE IF EXISTS accion_auditoria        CASCADE;
DROP TYPE IF EXISTS tipo_incidencia         CASCADE;
DROP TYPE IF EXISTS estado_importacion      CASCADE;
DROP TYPE IF EXISTS formato_importacion     CASCADE;
DROP TYPE IF EXISTS formato_carnet          CASCADE;
DROP TYPE IF EXISTS origen_movimiento       CASCADE;
DROP TYPE IF EXISTS estado_autorizacion_mov CASCADE;
DROP TYPE IF EXISTS tipo_movimiento         CASCADE;
DROP TYPE IF EXISTS tipo_observacion        CASCADE;
DROP TYPE IF EXISTS tipo_autorizacion       CASCADE;
DROP TYPE IF EXISTS estado_matricula        CASCADE;
DROP TYPE IF EXISTS cargo_direccion         CASCADE;
DROP TYPE IF EXISTS turno_conserje          CASCADE;
DROP TYPE IF EXISTS rol_usuario             CASCADE;

-- =============================================================================
-- 1. EXTENSIONES Y FUNCIONES AUXILIARES
-- =============================================================================
-- unaccent + pg_trgm: búsqueda parcial insensible a mayúsculas y tildes
-- (RF-05, regla 1) con índices GIN (estrategia R-01 de la Sesión 8).
CREATE EXTENSION IF NOT EXISTS unaccent;
CREATE EXTENSION IF NOT EXISTS pg_trgm;

-- unaccent() es STABLE; para poder usarla en un índice funcional se envuelve
-- en una función IMMUTABLE que fija el diccionario.
CREATE FUNCTION f_unaccent(texto text)
RETURNS text
LANGUAGE sql IMMUTABLE PARALLEL SAFE STRICT
AS $$ SELECT public.unaccent('public.unaccent'::regdictionary, texto) $$;

-- Mantiene updated_at al día en cada UPDATE.
CREATE FUNCTION fn_set_updated_at()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at := now();
    RETURN NEW;
END;
$$;

-- Garantiza la inmutabilidad de tablas de trazabilidad (RF-09 regla 2, RNF-03).
CREATE FUNCTION fn_bloquear_modificacion()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION 'La tabla % es inmutable: operación % no permitida', TG_TABLE_NAME, TG_OP
        USING ERRCODE = 'integrity_constraint_violation';
END;
$$;

-- =============================================================================
-- 2. TIPOS ENUMERADOS (valores cerrados)
-- =============================================================================
CREATE TYPE rol_usuario             AS ENUM ('ROLE_ADMIN', 'ROLE_CONSERJE', 'ROLE_DIRECCION');
CREATE TYPE turno_conserje          AS ENUM ('MANANA', 'TARDE', 'PARTIDO');
CREATE TYPE cargo_direccion         AS ENUM ('DIRECTOR', 'VICEDIRECTOR', 'JEFE_ESTUDIOS', 'SECRETARIO');
CREATE TYPE estado_matricula        AS ENUM ('ACTIVA', 'BAJA');
CREATE TYPE tipo_autorizacion       AS ENUM ('PERMANENTE', 'PUNTUAL');
CREATE TYPE tipo_observacion        AS ENUM ('CONTRATO_LABORAL', 'CONVALIDACION', 'EXCEPCION_HORARIA', 'OTRA');
CREATE TYPE tipo_movimiento         AS ENUM ('ENTRADA', 'SALIDA');
CREATE TYPE estado_autorizacion_mov AS ENUM ('NO_REQUERIDA', 'MAYOR_EDAD', 'AUTORIZACION_PREVIA', 'EXCEPCIONAL', 'DENEGADA');
CREATE TYPE origen_movimiento       AS ENUM ('ONLINE', 'OFFLINE_SYNC');
CREATE TYPE formato_importacion     AS ENUM ('CSV', 'XML');
CREATE TYPE estado_importacion      AS ENUM ('EN_PROCESO', 'COMPLETADA', 'COMPLETADA_CON_AVISOS', 'FALLIDA');
CREATE TYPE tipo_incidencia         AS ENUM ('SIN_FECHA_NACIMIENTO', 'SIN_IDENTIFICADOR', 'FORMATO_INVALIDO', 'DUPLICADO_EN_FICHERO');
CREATE TYPE formato_carnet          AS ENUM ('PDF', 'PNG');
CREATE TYPE accion_auditoria        AS ENUM (
    'LOGIN_OK', 'LOGIN_FALLIDO',
    'USUARIO_CREADO', 'USUARIO_MODIFICADO', 'USUARIO_DESACTIVADO',
    'IMPORTACION_SENECA',
    'SALIDA_EXCEPCIONAL',
    'OBSERVACION_CREADA', 'OBSERVACION_MODIFICADA',
    'AUTORIZACION_REGISTRADA', 'AUTORIZACION_REVOCADA',
    'CARNET_GENERADO'
);

-- =============================================================================
-- 3. TABLA TÉCNICA DE LA POC (health check de la Sesión 8)
-- =============================================================================
CREATE TABLE system_status (
    id          INTEGER      GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
    message     VARCHAR(120) NOT NULL,
    created_at  TIMESTAMPTZ  NOT NULL DEFAULT now()
);

-- =============================================================================
-- 4. JERARQUÍA DE USUARIOS (herencia · Tabla por Subclase)
--    Superclase: usuarios · Subclases: administradores, conserjes,
--    miembros_direccion. Especialización TOTAL y DISJUNTA:
--      · Disjunta: cada subclase repite el discriminador `rol` con un CHECK de
--        valor fijo y una FK compuesta (usuario_id, rol) -> usuarios(id, rol);
--        así un usuario solo puede existir en la subclase que coincide con su rol.
--      · Total: la capa de servicio crea usuario + subclase en la misma
--        transacción (Prisma $transaction).
-- =============================================================================
CREATE TABLE usuarios (
    id             INTEGER      GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
    email          VARCHAR(255) NOT NULL,
    password_hash  VARCHAR(255) NOT NULL,
    nombre         VARCHAR(80)  NOT NULL,
    apellidos      VARCHAR(120) NOT NULL,
    rol            rol_usuario  NOT NULL,
    activo         BOOLEAN      NOT NULL DEFAULT true,
    ultimo_acceso  TIMESTAMPTZ,
    created_at     TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at     TIMESTAMPTZ  NOT NULL DEFAULT now(),

    CONSTRAINT uq_usuarios_email      UNIQUE (email),                    -- RF-02 regla 2 (409 Conflict)
    CONSTRAINT uq_usuarios_id_rol     UNIQUE (id, rol),                  -- destino de las FK de las subclases
    CONSTRAINT ck_usuarios_email      CHECK (email = lower(email) AND email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
    CONSTRAINT ck_usuarios_hash       CHECK (password_hash ~ '^\$2[aby]\$\d{2}\$'), -- RNF-02: solo hashes BCrypt
    CONSTRAINT ck_usuarios_nombre     CHECK (btrim(nombre) <> '' AND btrim(apellidos) <> '')
);
COMMENT ON TABLE  usuarios     IS 'Superclase del personal autorizado (RF-01, RF-02).';
COMMENT ON COLUMN usuarios.rol IS 'Discriminador de la jerarquía y rol RBAC incluido en el JWT.';

CREATE TABLE administradores (
    usuario_id     INTEGER     PRIMARY KEY,
    rol            rol_usuario NOT NULL DEFAULT 'ROLE_ADMIN',
    es_superadmin  BOOLEAN     NOT NULL DEFAULT false,

    CONSTRAINT uq_administradores_usuario_rol UNIQUE (usuario_id, rol),   -- necesario para la relación 1:1 en Prisma
    CONSTRAINT ck_administradores_rol CHECK (rol = 'ROLE_ADMIN'),
    CONSTRAINT fk_administradores_usuario FOREIGN KEY (usuario_id, rol)
        REFERENCES usuarios (id, rol) ON DELETE CASCADE ON UPDATE RESTRICT
);
COMMENT ON TABLE administradores IS 'Subclase: administradores del centro (gestión de usuarios e importación de Séneca).';

CREATE TABLE conserjes (
    usuario_id     INTEGER        PRIMARY KEY,
    rol            rol_usuario    NOT NULL DEFAULT 'ROLE_CONSERJE',
    turno          turno_conserje NOT NULL DEFAULT 'MANANA',
    punto_acceso   VARCHAR(60)    NOT NULL DEFAULT 'Conserjería principal',

    CONSTRAINT uq_conserjes_usuario_rol UNIQUE (usuario_id, rol),   -- necesario para la relación 1:1 en Prisma
    CONSTRAINT ck_conserjes_rol CHECK (rol = 'ROLE_CONSERJE'),
    CONSTRAINT fk_conserjes_usuario FOREIGN KEY (usuario_id, rol)
        REFERENCES usuarios (id, rol) ON DELETE CASCADE ON UPDATE RESTRICT
);
COMMENT ON TABLE conserjes IS 'Subclase: personal de conserjería que registra movimientos (RF-05..RF-09).';

CREATE TABLE miembros_direccion (
    usuario_id     INTEGER         PRIMARY KEY,
    rol            rol_usuario     NOT NULL DEFAULT 'ROLE_DIRECCION',
    cargo          cargo_direccion NOT NULL,

    CONSTRAINT uq_miembros_direccion_usuario_rol UNIQUE (usuario_id, rol),   -- necesario para la relación 1:1 en Prisma
    CONSTRAINT ck_miembros_direccion_rol CHECK (rol = 'ROLE_DIRECCION'),
    CONSTRAINT fk_miembros_direccion_usuario FOREIGN KEY (usuario_id, rol)
        REFERENCES usuarios (id, rol) ON DELETE CASCADE ON UPDATE RESTRICT
);
COMMENT ON TABLE miembros_direccion IS 'Subclase: equipo directivo / jefatura de estudios (supervisión, RF-10).';

-- =============================================================================
-- 5. ORGANIZACIÓN ACADÉMICA
-- =============================================================================
CREATE TABLE cursos_academicos (
    id            INTEGER     GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
    nombre        VARCHAR(9)  NOT NULL,                 -- p. ej. '2026-2027'
    fecha_inicio  DATE        NOT NULL,
    fecha_fin     DATE        NOT NULL,
    vigente       BOOLEAN     NOT NULL DEFAULT false,

    CONSTRAINT uq_cursos_academicos_nombre UNIQUE (nombre),
    CONSTRAINT ck_cursos_academicos_nombre CHECK (nombre ~ '^\d{4}-\d{4}$'),
    CONSTRAINT ck_cursos_academicos_fechas CHECK (fecha_fin > fecha_inicio)
);
-- Solo puede haber un curso académico vigente a la vez (RF-07 regla 1).
CREATE UNIQUE INDEX uq_cursos_academicos_vigente ON cursos_academicos (vigente) WHERE vigente;

CREATE TABLE grupos (
    id                  INTEGER     GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
    curso_academico_id  INTEGER     NOT NULL,
    nombre              VARCHAR(40) NOT NULL,          -- p. ej. '2º DAW A'
    ensenanza           VARCHAR(80) NOT NULL,          -- p. ej. 'CFGS Desarrollo de Aplicaciones Web'
    nivel               SMALLINT    NOT NULL,          -- 1º, 2º, ...

    CONSTRAINT uq_grupos_curso_nombre UNIQUE (curso_academico_id, nombre),
    CONSTRAINT ck_grupos_nivel        CHECK (nivel BETWEEN 1 AND 6),
    CONSTRAINT fk_grupos_curso_academico FOREIGN KEY (curso_academico_id)
        REFERENCES cursos_academicos (id) ON DELETE RESTRICT
);

-- =============================================================================
-- 6. ALUMNADO (datos procedentes de Séneca)
-- =============================================================================
CREATE TABLE alumnos (
    id                INTEGER      GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
    nia               VARCHAR(20)  NOT NULL,                       -- identificador Séneca (upsert RF-03)
    dni_nie           VARCHAR(9),                                  -- opcional en menores
    nombre            VARCHAR(80)  NOT NULL,
    apellidos         VARCHAR(120) NOT NULL,
    fecha_nacimiento  DATE,                                        -- NULL => nunca mayor de edad (RF-04)
    foto_path         VARCHAR(255),                                -- ruta en el volumen de fotografías
    qr_token          UUID         NOT NULL DEFAULT gen_random_uuid(), -- identificador opaco (RF-08 regla 1)
    activo            BOOLEAN      NOT NULL DEFAULT true,
    created_at        TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at        TIMESTAMPTZ  NOT NULL DEFAULT now(),

    CONSTRAINT uq_alumnos_nia      UNIQUE (nia),
    CONSTRAINT uq_alumnos_dni_nie  UNIQUE (dni_nie),
    CONSTRAINT uq_alumnos_qr_token UNIQUE (qr_token),
    CONSTRAINT ck_alumnos_nia      CHECK (nia ~ '^[0-9]{5,20}$'),
    CONSTRAINT ck_alumnos_dni_nie  CHECK (dni_nie ~ '^([0-9]{8}[A-Z]|[XYZ][0-9]{7}[A-Z])$'),
    CONSTRAINT ck_alumnos_fecha    CHECK (fecha_nacimiento > DATE '1900-01-01'),
    CONSTRAINT ck_alumnos_nombre   CHECK (btrim(nombre) <> '' AND btrim(apellidos) <> '')
);
COMMENT ON TABLE  alumnos                  IS 'Censo del alumnado importado de Séneca. La mayoría de edad NO se almacena: se calcula (v_alumnos_acceso).';
COMMENT ON COLUMN alumnos.fecha_nacimiento IS 'Dato sensible: nunca sale de la API (DTO). NULL tras cuarentena => Luz Roja.';

-- Relación N:M Alumno <-> Grupo resuelta con tabla intermedia (un alumno se
-- matricula en distintos grupos a lo largo de los cursos académicos).
CREATE TABLE matriculas (
    id           INTEGER          GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
    alumno_id    INTEGER          NOT NULL,
    grupo_id     INTEGER          NOT NULL,
    estado       estado_matricula NOT NULL DEFAULT 'ACTIVA',
    fecha_alta   DATE             NOT NULL DEFAULT CURRENT_DATE,
    fecha_baja   DATE,

    CONSTRAINT uq_matriculas_alumno_grupo UNIQUE (alumno_id, grupo_id),
    CONSTRAINT ck_matriculas_baja CHECK (
        (estado = 'ACTIVA' AND fecha_baja IS NULL) OR
        (estado = 'BAJA'   AND fecha_baja IS NOT NULL AND fecha_baja >= fecha_alta)
    ),
    CONSTRAINT fk_matriculas_alumno FOREIGN KEY (alumno_id)
        REFERENCES alumnos (id) ON DELETE CASCADE,
    CONSTRAINT fk_matriculas_grupo  FOREIGN KEY (grupo_id)
        REFERENCES grupos (id)  ON DELETE RESTRICT
);
-- Un alumno solo puede tener una matrícula activa a la vez.
CREATE UNIQUE INDEX uq_matriculas_una_activa ON matriculas (alumno_id) WHERE estado = 'ACTIVA';

-- =============================================================================
-- 7. OBSERVACIONES Y AUTORIZACIONES (RF-09, RF-10)
-- =============================================================================
CREATE TABLE observaciones (
    id            INTEGER          GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
    alumno_id     INTEGER          NOT NULL,
    autor_id      INTEGER          NOT NULL,              -- ROLE_ADMIN o ROLE_DIRECCION (RF-10 regla 1, capa de servicio)
    tipo          tipo_observacion NOT NULL DEFAULT 'OTRA',
    texto         VARCHAR(500)     NOT NULL,
    sensible      BOOLEAN          NOT NULL DEFAULT true, -- se oculta en la vista rápida de menores (RF-06)
    fecha_inicio  DATE             NOT NULL DEFAULT CURRENT_DATE,
    fecha_fin     DATE,                                   -- NULL = permanente
    created_at    TIMESTAMPTZ      NOT NULL DEFAULT now(),
    updated_at    TIMESTAMPTZ      NOT NULL DEFAULT now(),

    CONSTRAINT ck_observaciones_texto  CHECK (length(btrim(texto)) >= 3),
    CONSTRAINT ck_observaciones_fechas CHECK (fecha_fin IS NULL OR fecha_fin >= fecha_inicio),
    CONSTRAINT fk_observaciones_alumno FOREIGN KEY (alumno_id)
        REFERENCES alumnos (id)  ON DELETE CASCADE,
    CONSTRAINT fk_observaciones_autor  FOREIGN KEY (autor_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT
);

-- Autorización paterna/tutorial previa que permite la salida de un menor.
CREATE TABLE autorizaciones_salida (
    id                 INTEGER           GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
    alumno_id          INTEGER           NOT NULL,
    registrada_por_id  INTEGER           NOT NULL,
    tipo               tipo_autorizacion NOT NULL,
    tutor_legal        VARCHAR(160)      NOT NULL,         -- quien firma la autorización
    motivo             VARCHAR(300)      NOT NULL,
    fecha_inicio       DATE              NOT NULL,
    fecha_fin          DATE,
    hora_desde         TIME,
    hora_hasta         TIME,
    revocada_en        TIMESTAMPTZ,
    created_at         TIMESTAMPTZ       NOT NULL DEFAULT now(),

    CONSTRAINT ck_autorizaciones_fechas  CHECK (fecha_fin IS NULL OR fecha_fin >= fecha_inicio),
    CONSTRAINT ck_autorizaciones_puntual CHECK (tipo = 'PERMANENTE' OR fecha_fin IS NOT NULL),
    CONSTRAINT ck_autorizaciones_horas   CHECK (
        (hora_desde IS NULL AND hora_hasta IS NULL) OR
        (hora_desde IS NOT NULL AND hora_hasta IS NOT NULL AND hora_hasta > hora_desde)
    ),
    CONSTRAINT fk_autorizaciones_alumno  FOREIGN KEY (alumno_id)
        REFERENCES alumnos (id)  ON DELETE CASCADE,
    CONSTRAINT fk_autorizaciones_usuario FOREIGN KEY (registrada_por_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT
);

-- =============================================================================
-- 8. MOVIMIENTOS DE ENTRADA / SALIDA (RF-09, RF-11) · tabla inmutable
-- =============================================================================
CREATE TABLE movimientos (
    id                   BIGINT                  GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
    alumno_id            INTEGER                 NOT NULL,
    conserje_id          INTEGER                 NOT NULL,
    autorizacion_id      INTEGER,
    tipo                 tipo_movimiento         NOT NULL,
    estado_autorizacion  estado_autorizacion_mov NOT NULL,
    motivo_excepcion     VARCHAR(300),
    observacion_puntual  VARCHAR(300),
    fecha_hora           TIMESTAMPTZ             NOT NULL,                 -- momento real (se conserva en modo offline)
    registrado_en        TIMESTAMPTZ             NOT NULL DEFAULT now(),   -- llegada al servidor
    origen               origen_movimiento       NOT NULL DEFAULT 'ONLINE',
    client_uuid          UUID                    NOT NULL DEFAULT gen_random_uuid(), -- idempotencia de la cola offline

    CONSTRAINT uq_movimientos_client_uuid UNIQUE (client_uuid),
    -- Las entradas no requieren autorización; las salidas siempre declaran su base legal.
    CONSTRAINT ck_movimientos_tipo_estado CHECK (
        (tipo = 'ENTRADA' AND estado_autorizacion =  'NO_REQUERIDA') OR
        (tipo = 'SALIDA'  AND estado_autorizacion <> 'NO_REQUERIDA')
    ),
    -- Una salida por autorización previa debe referenciarla, y solo ella.
    CONSTRAINT ck_movimientos_autorizacion CHECK (
        (estado_autorizacion = 'AUTORIZACION_PREVIA') = (autorizacion_id IS NOT NULL)
    ),
    -- RF-09 regla 1: una salida excepcional exige motivo justificado.
    CONSTRAINT ck_movimientos_excepcion CHECK (
        (estado_autorizacion =  'EXCEPCIONAL' AND motivo_excepcion IS NOT NULL AND length(btrim(motivo_excepcion)) >= 10) OR
        (estado_autorizacion <> 'EXCEPCIONAL' AND motivo_excepcion IS NULL)
    ),
    -- El momento real no puede estar en el futuro respecto a la recepción (margen de reloj de 5 min).
    CONSTRAINT ck_movimientos_fecha CHECK (fecha_hora <= registrado_en + INTERVAL '5 minutes'),
    CONSTRAINT fk_movimientos_alumno       FOREIGN KEY (alumno_id)
        REFERENCES alumnos (id)               ON DELETE RESTRICT,
    CONSTRAINT fk_movimientos_conserje     FOREIGN KEY (conserje_id)
        REFERENCES conserjes (usuario_id)     ON DELETE RESTRICT,
    CONSTRAINT fk_movimientos_autorizacion FOREIGN KEY (autorizacion_id)
        REFERENCES autorizaciones_salida (id) ON DELETE RESTRICT
);
COMMENT ON TABLE movimientos IS 'Histórico inmutable de entradas/salidas (RF-09 regla 2). UPDATE/DELETE bloqueados por trigger.';

-- =============================================================================
-- 9. INGESTA DE SÉNECA (RF-03, RF-04)
-- =============================================================================
CREATE TABLE importaciones (
    id                  INTEGER             GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
    administrador_id    INTEGER             NOT NULL,
    curso_academico_id  INTEGER             NOT NULL,
    nombre_fichero      VARCHAR(255)        NOT NULL,
    formato             formato_importacion NOT NULL,
    estado              estado_importacion  NOT NULL DEFAULT 'EN_PROCESO',
    total_filas         INTEGER             NOT NULL DEFAULT 0,
    insertados          INTEGER             NOT NULL DEFAULT 0,
    actualizados        INTEGER             NOT NULL DEFAULT 0,
    iniciada_en         TIMESTAMPTZ         NOT NULL DEFAULT now(),
    finalizada_en       TIMESTAMPTZ,

    CONSTRAINT ck_importaciones_contadores CHECK (
        total_filas >= 0 AND insertados >= 0 AND actualizados >= 0 AND
        insertados + actualizados <= total_filas
    ),
    CONSTRAINT ck_importaciones_fin CHECK (
        (estado = 'EN_PROCESO' AND finalizada_en IS NULL) OR
        (estado <> 'EN_PROCESO' AND finalizada_en IS NOT NULL AND finalizada_en >= iniciada_en)
    ),
    CONSTRAINT fk_importaciones_administrador   FOREIGN KEY (administrador_id)
        REFERENCES administradores (usuario_id) ON DELETE RESTRICT,
    CONSTRAINT fk_importaciones_curso_academico FOREIGN KEY (curso_academico_id)
        REFERENCES cursos_academicos (id)       ON DELETE RESTRICT
);

-- Cuarentena: filas rechazadas sin detener la carga del resto (RF-04).
CREATE TABLE incidencias_importacion (
    id              INTEGER         GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
    importacion_id  INTEGER         NOT NULL,
    numero_linea    INTEGER         NOT NULL,
    tipo            tipo_incidencia NOT NULL,
    mensaje         VARCHAR(300)    NOT NULL,
    linea_original  TEXT,

    CONSTRAINT uq_incidencias_linea_tipo UNIQUE (importacion_id, numero_linea, tipo),
    CONSTRAINT ck_incidencias_linea      CHECK (numero_linea > 0),
    CONSTRAINT fk_incidencias_importacion FOREIGN KEY (importacion_id)
        REFERENCES importaciones (id) ON DELETE CASCADE
);

-- =============================================================================
-- 10. AUDITORÍA (RNF-03) · tabla inmutable
-- =============================================================================
CREATE TABLE registros_auditoria (
    id           BIGINT           GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
    usuario_id   INTEGER,                             -- NULL solo en LOGIN_FALLIDO de un email inexistente
    accion       accion_auditoria NOT NULL,
    entidad      VARCHAR(40),                         -- tabla afectada (p. ej. 'movimientos')
    entidad_id   BIGINT,
    detalle      VARCHAR(500),
    ip_origen    INET,
    created_at   TIMESTAMPTZ      NOT NULL DEFAULT now(),

    CONSTRAINT ck_auditoria_usuario CHECK (usuario_id IS NOT NULL OR accion = 'LOGIN_FALLIDO'),
    CONSTRAINT ck_auditoria_entidad CHECK ((entidad IS NULL) = (entidad_id IS NULL)),
    CONSTRAINT fk_auditoria_usuario FOREIGN KEY (usuario_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT
);

-- =============================================================================
-- 11. CARNETS DIGITALES (RF-08)
-- =============================================================================
CREATE TABLE emisiones_carnet (
    id              INTEGER        GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
    alumno_id       INTEGER        NOT NULL,
    emitido_por_id  INTEGER        NOT NULL,
    formato         formato_carnet NOT NULL DEFAULT 'PDF',
    emitido_en      TIMESTAMPTZ    NOT NULL DEFAULT now(),

    CONSTRAINT fk_emisiones_alumno  FOREIGN KEY (alumno_id)
        REFERENCES alumnos (id)                 ON DELETE CASCADE,
    CONSTRAINT fk_emisiones_usuario FOREIGN KEY (emitido_por_id)
        REFERENCES administradores (usuario_id) ON DELETE RESTRICT
);

-- =============================================================================
-- 12. TRIGGERS
-- =============================================================================
CREATE TRIGGER trg_usuarios_updated_at      BEFORE UPDATE ON usuarios
    FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();
CREATE TRIGGER trg_alumnos_updated_at       BEFORE UPDATE ON alumnos
    FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();
CREATE TRIGGER trg_observaciones_updated_at BEFORE UPDATE ON observaciones
    FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

CREATE TRIGGER trg_movimientos_inmutable  BEFORE UPDATE OR DELETE ON movimientos
    FOR EACH ROW EXECUTE FUNCTION fn_bloquear_modificacion();
CREATE TRIGGER trg_movimientos_no_truncate BEFORE TRUNCATE ON movimientos
    FOR EACH STATEMENT EXECUTE FUNCTION fn_bloquear_modificacion();
CREATE TRIGGER trg_auditoria_inmutable    BEFORE UPDATE OR DELETE ON registros_auditoria
    FOR EACH ROW EXECUTE FUNCTION fn_bloquear_modificacion();
CREATE TRIGGER trg_auditoria_no_truncate  BEFORE TRUNCATE ON registros_auditoria
    FOR EACH STATEMENT EXECUTE FUNCTION fn_bloquear_modificacion();

-- =============================================================================
-- 13. ÍNDICES
--     Las PK y UNIQUE ya crean su índice. Aquí se indexan las FK (PostgreSQL
--     no lo hace automáticamente) y las columnas de búsqueda (RNF-01 < 200 ms).
-- =============================================================================
-- Búsqueda rápida de conserjería (RF-05): parcial, sin tildes ni mayúsculas.
CREATE INDEX idx_alumnos_nombre_completo_trgm ON alumnos
    USING gin (f_unaccent(lower(nombre || ' ' || apellidos)) gin_trgm_ops);
CREATE INDEX idx_alumnos_apellidos_nombre     ON alumnos (apellidos, nombre);
CREATE INDEX idx_alumnos_activos              ON alumnos (id) WHERE activo;

-- Usuarios
CREATE INDEX idx_usuarios_rol_activo          ON usuarios (rol, activo);

-- Organización académica
CREATE INDEX idx_grupos_curso_academico       ON grupos (curso_academico_id);
CREATE INDEX idx_matriculas_grupo             ON matriculas (grupo_id);
-- (matriculas.alumno_id queda cubierta por uq_matriculas_alumno_grupo)

-- Observaciones y autorizaciones vigentes por alumno
CREATE INDEX idx_observaciones_alumno_vigencia ON observaciones (alumno_id, fecha_inicio, fecha_fin);
CREATE INDEX idx_observaciones_autor           ON observaciones (autor_id);
CREATE INDEX idx_autorizaciones_alumno_vigencia ON autorizaciones_salida (alumno_id, fecha_inicio, fecha_fin)
    WHERE revocada_en IS NULL;
CREATE INDEX idx_autorizaciones_registrada_por ON autorizaciones_salida (registrada_por_id);

-- Histórico de movimientos (ficha del alumno, informes de dirección)
CREATE INDEX idx_movimientos_alumno_fecha     ON movimientos (alumno_id, fecha_hora DESC);
CREATE INDEX idx_movimientos_fecha            ON movimientos (fecha_hora DESC);
CREATE INDEX idx_movimientos_conserje         ON movimientos (conserje_id);
CREATE INDEX idx_movimientos_autorizacion     ON movimientos (autorizacion_id) WHERE autorizacion_id IS NOT NULL;
CREATE INDEX idx_movimientos_excepcionales    ON movimientos (fecha_hora DESC) WHERE estado_autorizacion = 'EXCEPCIONAL';

-- Importaciones y cuarentena
CREATE INDEX idx_importaciones_administrador  ON importaciones (administrador_id);
CREATE INDEX idx_importaciones_curso          ON importaciones (curso_academico_id);
-- (incidencias_importacion.importacion_id queda cubierta por uq_incidencias_linea_tipo)

-- Auditoría
CREATE INDEX idx_auditoria_usuario_fecha      ON registros_auditoria (usuario_id, created_at DESC);
CREATE INDEX idx_auditoria_accion_fecha       ON registros_auditoria (accion, created_at DESC);

-- Carnets
CREATE INDEX idx_emisiones_alumno             ON emisiones_carnet (alumno_id);
CREATE INDEX idx_emisiones_emitido_por        ON emisiones_carnet (emitido_por_id);

-- =============================================================================
-- 14. VISTAS (atributos derivados: no se almacenan para respetar la 3FN)
-- =============================================================================
-- Ficha de acceso: edad y Luz Verde / Luz Roja calculadas en el momento de la
-- consulta (RF-06). Un alumno sin fecha de nacimiento es siempre ROJO (RF-04).
CREATE VIEW v_alumnos_acceso AS
SELECT a.id,
       a.nia,
       a.nombre,
       a.apellidos,
       a.nombre || ' ' || a.apellidos                                        AS nombre_completo,
       a.qr_token,
       a.foto_path,
       a.activo,
       date_part('year', age(CURRENT_DATE, a.fecha_nacimiento))::int         AS edad,
       COALESCE(age(CURRENT_DATE, a.fecha_nacimiento) >= INTERVAL '18 years', false) AS es_mayor_edad,
       CASE WHEN COALESCE(age(CURRENT_DATE, a.fecha_nacimiento) >= INTERVAL '18 years', false)
            THEN 'VERDE' ELSE 'ROJO' END                                     AS estado_luz,
       g.nombre                                                              AS grupo,
       ca.nombre                                                             AS curso_academico,
       (ca.id IS NOT NULL)                                                   AS matriculado_curso_vigente
FROM alumnos a
LEFT JOIN matriculas m         ON m.alumno_id = a.id AND m.estado = 'ACTIVA'
LEFT JOIN grupos g             ON g.id = m.grupo_id
LEFT JOIN cursos_academicos ca ON ca.id = g.curso_academico_id AND ca.vigente;

-- Observaciones visibles hoy en conserjería (RF-10 regla 2).
CREATE VIEW v_observaciones_vigentes AS
SELECT o.*
FROM observaciones o
WHERE o.fecha_inicio <= CURRENT_DATE
  AND (o.fecha_fin IS NULL OR o.fecha_fin >= CURRENT_DATE);

-- =============================================================================
-- 15. DATO INICIAL TÉCNICO (health check de la PoC)
-- =============================================================================
INSERT INTO system_status (message) VALUES ('Conexión DB operativa');

COMMIT;
