-- =============================================================================
--  VENTRY · SQL generado por Prisma 6.19.3 a partir de DB/schema.prisma
--  Comando: npx prisma migrate diff --from-empty --to-schema-datamodel DB/schema.prisma --script
--
--  Volcado de referencia (exigido por la tarea al usar un ORM). Difiere de
--  DB/init.sql porque Prisma NO genera: CHECK, triggers (inmutabilidad y
--  updated_at), vistas, índices parciales/únicos parciales, el índice GIN de
--  trigramas, COMMENT ON ni las sentencias DROP. Esos objetos se añaden a mano
--  en la migración (ver DOCS/DB_DESIGN.md §5.3). Verificado: entre la BD creada
--  con init.sql y schema.prisma, `prisma migrate diff` devuelve una migración vacía.
-- =============================================================================

-- CreateSchema
CREATE SCHEMA IF NOT EXISTS "public";

-- CreateExtension
CREATE EXTENSION IF NOT EXISTS "pg_trgm";

-- CreateExtension
CREATE EXTENSION IF NOT EXISTS "unaccent";

-- CreateEnum
CREATE TYPE "rol_usuario" AS ENUM ('ROLE_ADMIN', 'ROLE_CONSERJE', 'ROLE_DIRECCION');

-- CreateEnum
CREATE TYPE "turno_conserje" AS ENUM ('MANANA', 'TARDE', 'PARTIDO');

-- CreateEnum
CREATE TYPE "cargo_direccion" AS ENUM ('DIRECTOR', 'VICEDIRECTOR', 'JEFE_ESTUDIOS', 'SECRETARIO');

-- CreateEnum
CREATE TYPE "estado_matricula" AS ENUM ('ACTIVA', 'BAJA');

-- CreateEnum
CREATE TYPE "tipo_autorizacion" AS ENUM ('PERMANENTE', 'PUNTUAL');

-- CreateEnum
CREATE TYPE "tipo_observacion" AS ENUM ('CONTRATO_LABORAL', 'CONVALIDACION', 'EXCEPCION_HORARIA', 'OTRA');

-- CreateEnum
CREATE TYPE "tipo_movimiento" AS ENUM ('ENTRADA', 'SALIDA');

-- CreateEnum
CREATE TYPE "estado_autorizacion_mov" AS ENUM ('NO_REQUERIDA', 'MAYOR_EDAD', 'AUTORIZACION_PREVIA', 'EXCEPCIONAL', 'DENEGADA');

-- CreateEnum
CREATE TYPE "origen_movimiento" AS ENUM ('ONLINE', 'OFFLINE_SYNC');

-- CreateEnum
CREATE TYPE "formato_importacion" AS ENUM ('CSV', 'XML');

-- CreateEnum
CREATE TYPE "estado_importacion" AS ENUM ('EN_PROCESO', 'COMPLETADA', 'COMPLETADA_CON_AVISOS', 'FALLIDA');

-- CreateEnum
CREATE TYPE "tipo_incidencia" AS ENUM ('SIN_FECHA_NACIMIENTO', 'SIN_IDENTIFICADOR', 'FORMATO_INVALIDO', 'DUPLICADO_EN_FICHERO');

-- CreateEnum
CREATE TYPE "formato_carnet" AS ENUM ('PDF', 'PNG');

-- CreateEnum
CREATE TYPE "accion_auditoria" AS ENUM ('LOGIN_OK', 'LOGIN_FALLIDO', 'USUARIO_CREADO', 'USUARIO_MODIFICADO', 'USUARIO_DESACTIVADO', 'IMPORTACION_SENECA', 'SALIDA_EXCEPCIONAL', 'OBSERVACION_CREADA', 'OBSERVACION_MODIFICADA', 'AUTORIZACION_REGISTRADA', 'AUTORIZACION_REVOCADA', 'CARNET_GENERADO');

-- CreateTable
CREATE TABLE "system_status" (
    "id" SERIAL NOT NULL,
    "message" VARCHAR(120) NOT NULL,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "system_status_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "usuarios" (
    "id" SERIAL NOT NULL,
    "email" VARCHAR(255) NOT NULL,
    "password_hash" VARCHAR(255) NOT NULL,
    "nombre" VARCHAR(80) NOT NULL,
    "apellidos" VARCHAR(120) NOT NULL,
    "rol" "rol_usuario" NOT NULL,
    "activo" BOOLEAN NOT NULL DEFAULT true,
    "ultimo_acceso" TIMESTAMPTZ(6),
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "usuarios_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "administradores" (
    "usuario_id" INTEGER NOT NULL,
    "rol" "rol_usuario" NOT NULL DEFAULT 'ROLE_ADMIN',
    "es_superadmin" BOOLEAN NOT NULL DEFAULT false,

    CONSTRAINT "administradores_pkey" PRIMARY KEY ("usuario_id")
);

-- CreateTable
CREATE TABLE "conserjes" (
    "usuario_id" INTEGER NOT NULL,
    "rol" "rol_usuario" NOT NULL DEFAULT 'ROLE_CONSERJE',
    "turno" "turno_conserje" NOT NULL DEFAULT 'MANANA',
    "punto_acceso" VARCHAR(60) NOT NULL DEFAULT 'Conserjería principal',

    CONSTRAINT "conserjes_pkey" PRIMARY KEY ("usuario_id")
);

-- CreateTable
CREATE TABLE "miembros_direccion" (
    "usuario_id" INTEGER NOT NULL,
    "rol" "rol_usuario" NOT NULL DEFAULT 'ROLE_DIRECCION',
    "cargo" "cargo_direccion" NOT NULL,

    CONSTRAINT "miembros_direccion_pkey" PRIMARY KEY ("usuario_id")
);

-- CreateTable
CREATE TABLE "cursos_academicos" (
    "id" SERIAL NOT NULL,
    "nombre" VARCHAR(9) NOT NULL,
    "fecha_inicio" DATE NOT NULL,
    "fecha_fin" DATE NOT NULL,
    "vigente" BOOLEAN NOT NULL DEFAULT false,

    CONSTRAINT "cursos_academicos_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "grupos" (
    "id" SERIAL NOT NULL,
    "curso_academico_id" INTEGER NOT NULL,
    "nombre" VARCHAR(40) NOT NULL,
    "ensenanza" VARCHAR(80) NOT NULL,
    "nivel" SMALLINT NOT NULL,

    CONSTRAINT "grupos_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "alumnos" (
    "id" SERIAL NOT NULL,
    "nia" VARCHAR(20) NOT NULL,
    "dni_nie" VARCHAR(9),
    "nombre" VARCHAR(80) NOT NULL,
    "apellidos" VARCHAR(120) NOT NULL,
    "fecha_nacimiento" DATE,
    "foto_path" VARCHAR(255),
    "qr_token" UUID NOT NULL DEFAULT gen_random_uuid(),
    "activo" BOOLEAN NOT NULL DEFAULT true,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "alumnos_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "matriculas" (
    "id" SERIAL NOT NULL,
    "alumno_id" INTEGER NOT NULL,
    "grupo_id" INTEGER NOT NULL,
    "estado" "estado_matricula" NOT NULL DEFAULT 'ACTIVA',
    "fecha_alta" DATE NOT NULL DEFAULT CURRENT_DATE,
    "fecha_baja" DATE,

    CONSTRAINT "matriculas_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "observaciones" (
    "id" SERIAL NOT NULL,
    "alumno_id" INTEGER NOT NULL,
    "autor_id" INTEGER NOT NULL,
    "tipo" "tipo_observacion" NOT NULL DEFAULT 'OTRA',
    "texto" VARCHAR(500) NOT NULL,
    "sensible" BOOLEAN NOT NULL DEFAULT true,
    "fecha_inicio" DATE NOT NULL DEFAULT CURRENT_DATE,
    "fecha_fin" DATE,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "observaciones_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "autorizaciones_salida" (
    "id" SERIAL NOT NULL,
    "alumno_id" INTEGER NOT NULL,
    "registrada_por_id" INTEGER NOT NULL,
    "tipo" "tipo_autorizacion" NOT NULL,
    "tutor_legal" VARCHAR(160) NOT NULL,
    "motivo" VARCHAR(300) NOT NULL,
    "fecha_inicio" DATE NOT NULL,
    "fecha_fin" DATE,
    "hora_desde" TIME(6),
    "hora_hasta" TIME(6),
    "revocada_en" TIMESTAMPTZ(6),
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "autorizaciones_salida_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "movimientos" (
    "id" BIGSERIAL NOT NULL,
    "alumno_id" INTEGER NOT NULL,
    "conserje_id" INTEGER NOT NULL,
    "autorizacion_id" INTEGER,
    "tipo" "tipo_movimiento" NOT NULL,
    "estado_autorizacion" "estado_autorizacion_mov" NOT NULL,
    "motivo_excepcion" VARCHAR(300),
    "observacion_puntual" VARCHAR(300),
    "fecha_hora" TIMESTAMPTZ(6) NOT NULL,
    "registrado_en" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "origen" "origen_movimiento" NOT NULL DEFAULT 'ONLINE',
    "client_uuid" UUID NOT NULL DEFAULT gen_random_uuid(),

    CONSTRAINT "movimientos_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "importaciones" (
    "id" SERIAL NOT NULL,
    "administrador_id" INTEGER NOT NULL,
    "curso_academico_id" INTEGER NOT NULL,
    "nombre_fichero" VARCHAR(255) NOT NULL,
    "formato" "formato_importacion" NOT NULL,
    "estado" "estado_importacion" NOT NULL DEFAULT 'EN_PROCESO',
    "total_filas" INTEGER NOT NULL DEFAULT 0,
    "insertados" INTEGER NOT NULL DEFAULT 0,
    "actualizados" INTEGER NOT NULL DEFAULT 0,
    "iniciada_en" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "finalizada_en" TIMESTAMPTZ(6),

    CONSTRAINT "importaciones_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "incidencias_importacion" (
    "id" SERIAL NOT NULL,
    "importacion_id" INTEGER NOT NULL,
    "numero_linea" INTEGER NOT NULL,
    "tipo" "tipo_incidencia" NOT NULL,
    "mensaje" VARCHAR(300) NOT NULL,
    "linea_original" TEXT,

    CONSTRAINT "incidencias_importacion_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "registros_auditoria" (
    "id" BIGSERIAL NOT NULL,
    "usuario_id" INTEGER,
    "accion" "accion_auditoria" NOT NULL,
    "entidad" VARCHAR(40),
    "entidad_id" BIGINT,
    "detalle" VARCHAR(500),
    "ip_origen" INET,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "registros_auditoria_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "emisiones_carnet" (
    "id" SERIAL NOT NULL,
    "alumno_id" INTEGER NOT NULL,
    "emitido_por_id" INTEGER NOT NULL,
    "formato" "formato_carnet" NOT NULL DEFAULT 'PDF',
    "emitido_en" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "emisiones_carnet_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "uq_usuarios_email" ON "usuarios"("email");

-- CreateIndex
CREATE INDEX "idx_usuarios_rol_activo" ON "usuarios"("rol", "activo");

-- CreateIndex
CREATE UNIQUE INDEX "uq_usuarios_id_rol" ON "usuarios"("id", "rol");

-- CreateIndex
CREATE UNIQUE INDEX "uq_administradores_usuario_rol" ON "administradores"("usuario_id", "rol");

-- CreateIndex
CREATE UNIQUE INDEX "uq_conserjes_usuario_rol" ON "conserjes"("usuario_id", "rol");

-- CreateIndex
CREATE UNIQUE INDEX "uq_miembros_direccion_usuario_rol" ON "miembros_direccion"("usuario_id", "rol");

-- CreateIndex
CREATE UNIQUE INDEX "uq_cursos_academicos_nombre" ON "cursos_academicos"("nombre");

-- CreateIndex
CREATE INDEX "idx_grupos_curso_academico" ON "grupos"("curso_academico_id");

-- CreateIndex
CREATE UNIQUE INDEX "uq_grupos_curso_nombre" ON "grupos"("curso_academico_id", "nombre");

-- CreateIndex
CREATE UNIQUE INDEX "uq_alumnos_nia" ON "alumnos"("nia");

-- CreateIndex
CREATE UNIQUE INDEX "uq_alumnos_dni_nie" ON "alumnos"("dni_nie");

-- CreateIndex
CREATE UNIQUE INDEX "uq_alumnos_qr_token" ON "alumnos"("qr_token");

-- CreateIndex
CREATE INDEX "idx_alumnos_apellidos_nombre" ON "alumnos"("apellidos", "nombre");

-- CreateIndex
CREATE INDEX "idx_matriculas_grupo" ON "matriculas"("grupo_id");

-- CreateIndex
CREATE UNIQUE INDEX "uq_matriculas_alumno_grupo" ON "matriculas"("alumno_id", "grupo_id");

-- CreateIndex
CREATE INDEX "idx_observaciones_alumno_vigencia" ON "observaciones"("alumno_id", "fecha_inicio", "fecha_fin");

-- CreateIndex
CREATE INDEX "idx_observaciones_autor" ON "observaciones"("autor_id");

-- CreateIndex
CREATE INDEX "idx_autorizaciones_registrada_por" ON "autorizaciones_salida"("registrada_por_id");

-- CreateIndex
CREATE UNIQUE INDEX "uq_movimientos_client_uuid" ON "movimientos"("client_uuid");

-- CreateIndex
CREATE INDEX "idx_movimientos_alumno_fecha" ON "movimientos"("alumno_id", "fecha_hora" DESC);

-- CreateIndex
CREATE INDEX "idx_movimientos_fecha" ON "movimientos"("fecha_hora" DESC);

-- CreateIndex
CREATE INDEX "idx_movimientos_conserje" ON "movimientos"("conserje_id");

-- CreateIndex
CREATE INDEX "idx_importaciones_administrador" ON "importaciones"("administrador_id");

-- CreateIndex
CREATE INDEX "idx_importaciones_curso" ON "importaciones"("curso_academico_id");

-- CreateIndex
CREATE UNIQUE INDEX "uq_incidencias_linea_tipo" ON "incidencias_importacion"("importacion_id", "numero_linea", "tipo");

-- CreateIndex
CREATE INDEX "idx_auditoria_usuario_fecha" ON "registros_auditoria"("usuario_id", "created_at" DESC);

-- CreateIndex
CREATE INDEX "idx_auditoria_accion_fecha" ON "registros_auditoria"("accion", "created_at" DESC);

-- CreateIndex
CREATE INDEX "idx_emisiones_alumno" ON "emisiones_carnet"("alumno_id");

-- CreateIndex
CREATE INDEX "idx_emisiones_emitido_por" ON "emisiones_carnet"("emitido_por_id");

-- AddForeignKey
ALTER TABLE "administradores" ADD CONSTRAINT "fk_administradores_usuario" FOREIGN KEY ("usuario_id", "rol") REFERENCES "usuarios"("id", "rol") ON DELETE CASCADE ON UPDATE RESTRICT;

-- AddForeignKey
ALTER TABLE "conserjes" ADD CONSTRAINT "fk_conserjes_usuario" FOREIGN KEY ("usuario_id", "rol") REFERENCES "usuarios"("id", "rol") ON DELETE CASCADE ON UPDATE RESTRICT;

-- AddForeignKey
ALTER TABLE "miembros_direccion" ADD CONSTRAINT "fk_miembros_direccion_usuario" FOREIGN KEY ("usuario_id", "rol") REFERENCES "usuarios"("id", "rol") ON DELETE CASCADE ON UPDATE RESTRICT;

-- AddForeignKey
ALTER TABLE "grupos" ADD CONSTRAINT "fk_grupos_curso_academico" FOREIGN KEY ("curso_academico_id") REFERENCES "cursos_academicos"("id") ON DELETE RESTRICT ON UPDATE NO ACTION;

-- AddForeignKey
ALTER TABLE "matriculas" ADD CONSTRAINT "fk_matriculas_alumno" FOREIGN KEY ("alumno_id") REFERENCES "alumnos"("id") ON DELETE CASCADE ON UPDATE NO ACTION;

-- AddForeignKey
ALTER TABLE "matriculas" ADD CONSTRAINT "fk_matriculas_grupo" FOREIGN KEY ("grupo_id") REFERENCES "grupos"("id") ON DELETE RESTRICT ON UPDATE NO ACTION;

-- AddForeignKey
ALTER TABLE "observaciones" ADD CONSTRAINT "fk_observaciones_alumno" FOREIGN KEY ("alumno_id") REFERENCES "alumnos"("id") ON DELETE CASCADE ON UPDATE NO ACTION;

-- AddForeignKey
ALTER TABLE "observaciones" ADD CONSTRAINT "fk_observaciones_autor" FOREIGN KEY ("autor_id") REFERENCES "usuarios"("id") ON DELETE RESTRICT ON UPDATE NO ACTION;

-- AddForeignKey
ALTER TABLE "autorizaciones_salida" ADD CONSTRAINT "fk_autorizaciones_alumno" FOREIGN KEY ("alumno_id") REFERENCES "alumnos"("id") ON DELETE CASCADE ON UPDATE NO ACTION;

-- AddForeignKey
ALTER TABLE "autorizaciones_salida" ADD CONSTRAINT "fk_autorizaciones_usuario" FOREIGN KEY ("registrada_por_id") REFERENCES "usuarios"("id") ON DELETE RESTRICT ON UPDATE NO ACTION;

-- AddForeignKey
ALTER TABLE "movimientos" ADD CONSTRAINT "fk_movimientos_alumno" FOREIGN KEY ("alumno_id") REFERENCES "alumnos"("id") ON DELETE RESTRICT ON UPDATE NO ACTION;

-- AddForeignKey
ALTER TABLE "movimientos" ADD CONSTRAINT "fk_movimientos_conserje" FOREIGN KEY ("conserje_id") REFERENCES "conserjes"("usuario_id") ON DELETE RESTRICT ON UPDATE NO ACTION;

-- AddForeignKey
ALTER TABLE "movimientos" ADD CONSTRAINT "fk_movimientos_autorizacion" FOREIGN KEY ("autorizacion_id") REFERENCES "autorizaciones_salida"("id") ON DELETE RESTRICT ON UPDATE NO ACTION;

-- AddForeignKey
ALTER TABLE "importaciones" ADD CONSTRAINT "fk_importaciones_administrador" FOREIGN KEY ("administrador_id") REFERENCES "administradores"("usuario_id") ON DELETE RESTRICT ON UPDATE NO ACTION;

-- AddForeignKey
ALTER TABLE "importaciones" ADD CONSTRAINT "fk_importaciones_curso_academico" FOREIGN KEY ("curso_academico_id") REFERENCES "cursos_academicos"("id") ON DELETE RESTRICT ON UPDATE NO ACTION;

-- AddForeignKey
ALTER TABLE "incidencias_importacion" ADD CONSTRAINT "fk_incidencias_importacion" FOREIGN KEY ("importacion_id") REFERENCES "importaciones"("id") ON DELETE CASCADE ON UPDATE NO ACTION;

-- AddForeignKey
ALTER TABLE "registros_auditoria" ADD CONSTRAINT "fk_auditoria_usuario" FOREIGN KEY ("usuario_id") REFERENCES "usuarios"("id") ON DELETE RESTRICT ON UPDATE NO ACTION;

-- AddForeignKey
ALTER TABLE "emisiones_carnet" ADD CONSTRAINT "fk_emisiones_alumno" FOREIGN KEY ("alumno_id") REFERENCES "alumnos"("id") ON DELETE CASCADE ON UPDATE NO ACTION;

-- AddForeignKey
ALTER TABLE "emisiones_carnet" ADD CONSTRAINT "fk_emisiones_usuario" FOREIGN KEY ("emitido_por_id") REFERENCES "administradores"("usuario_id") ON DELETE RESTRICT ON UPDATE NO ACTION;

