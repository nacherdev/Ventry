-- =============================================================================
--  VENTRY · Datos de ejemplo (todos FICTICIOS) para desarrollo y pruebas
--  Ejecutar DESPUÉS de DB/init.sql:
--      psql -U <usuario> -d ventry_db -v ON_ERROR_STOP=1 -f DB/seed.sql
--  Contraseña de todas las cuentas de prueba: Ventry2026!
-- =============================================================================
\set ON_ERROR_STOP on
SET client_min_messages = warning;

BEGIN;

-- pgcrypto solo se usa aquí para generar hashes BCrypt ($2a$, coste 10, RNF-02).
CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- 1. Personal (superclase + subclase en la misma transacción) ------------------
INSERT INTO usuarios (id, email, password_hash, nombre, apellidos, rol) VALUES
  (1, 'admin@ventry.edu',     crypt('Ventry2026!', gen_salt('bf', 10)), 'Ana',    'Admin Prueba',     'ROLE_ADMIN'),
  (2, 'conserje1@ventry.edu', crypt('Ventry2026!', gen_salt('bf', 10)), 'Carlos', 'Conserje Prueba',  'ROLE_CONSERJE'),
  (3, 'conserje2@ventry.edu', crypt('Ventry2026!', gen_salt('bf', 10)), 'Lucía',  'Conserje Tarde',   'ROLE_CONSERJE'),
  (4, 'jefatura@ventry.edu',  crypt('Ventry2026!', gen_salt('bf', 10)), 'Diego',  'Jefatura Prueba',  'ROLE_DIRECCION');

INSERT INTO administradores    (usuario_id, es_superadmin) VALUES (1, true);
INSERT INTO conserjes          (usuario_id, turno, punto_acceso) VALUES
  (2, 'MANANA', 'Conserjería principal'),
  (3, 'TARDE',  'Puerta trasera');
INSERT INTO miembros_direccion (usuario_id, cargo) VALUES (4, 'JEFE_ESTUDIOS');

-- 2. Organización académica ----------------------------------------------------
INSERT INTO cursos_academicos (id, nombre, fecha_inicio, fecha_fin, vigente) VALUES
  (1, '2025-2026', '2025-09-15', '2026-06-30', false),
  (2, '2026-2027', '2026-09-15', '2027-06-30', true);

INSERT INTO grupos (id, curso_academico_id, nombre, ensenanza, nivel) VALUES
  (1, 1, '1º DAW A', 'CFGS Desarrollo de Aplicaciones Web', 1),
  (2, 2, '2º DAW A', 'CFGS Desarrollo de Aplicaciones Web', 2),
  (3, 2, '1º BACH B', 'Bachillerato de Ciencias',            1);

-- 3. Alumnado (fechas relativas a hoy para que la Luz Verde/Roja sea estable) --
INSERT INTO alumnos (id, nia, dni_nie, nombre, apellidos, fecha_nacimiento) VALUES
  (1, '1000001', '00000001R', 'María',  'Martínez Ruiz',  CURRENT_DATE - INTERVAL '20 years'),
  (2, '1000002', NULL,        'Rocío',  'Romero Gil',     CURRENT_DATE - INTERVAL '16 years'),
  (3, '1000003', 'X0000003T', 'Martín', 'Núñez Ortega',   CURRENT_DATE - INTERVAL '18 years'),
  (4, '1000004', NULL,        'Roberto','Sánchez López',  CURRENT_DATE - INTERVAL '17 years 11 months'),
  (5, '1000005', NULL,        'Lucía',  'Peña Álvarez',   NULL);            -- en cuarentena: sin fecha

INSERT INTO matriculas (alumno_id, grupo_id, estado, fecha_alta, fecha_baja) VALUES
  (1, 1, 'BAJA',   '2025-09-15', '2026-06-30'),   -- curso anterior
  (1, 2, 'ACTIVA', '2026-09-15', NULL),
  (2, 3, 'ACTIVA', '2026-09-15', NULL),
  (3, 2, 'ACTIVA', '2026-09-15', NULL),
  (4, 3, 'ACTIVA', '2026-09-15', NULL),
  (5, 3, 'ACTIVA', '2026-09-15', NULL);

-- 4. Observaciones y autorizaciones -------------------------------------------
INSERT INTO observaciones (alumno_id, autor_id, tipo, texto, fecha_inicio, fecha_fin) VALUES
  (1, 4, 'CONTRATO_LABORAL', 'Sale a las 13:30 por contrato de trabajo', CURRENT_DATE - 30, NULL),
  (3, 4, 'CONVALIDACION',    'Convalida primera hora',                   CURRENT_DATE - 60, CURRENT_DATE - 1); -- caducada

INSERT INTO autorizaciones_salida (id, alumno_id, registrada_por_id, tipo, tutor_legal, motivo, fecha_inicio, fecha_fin) VALUES
  (1, 2, 4, 'PUNTUAL', 'Madre/tutora legal (ficticia)', 'Cita médica', CURRENT_DATE, CURRENT_DATE);

-- 5. Movimientos ----------------------------------------------------------------
INSERT INTO movimientos (alumno_id, conserje_id, autorizacion_id, tipo, estado_autorizacion, motivo_excepcion, fecha_hora, origen) VALUES
  (1, 2, NULL, 'ENTRADA', 'NO_REQUERIDA',        NULL, now() - INTERVAL '5 hours', 'ONLINE'),
  (1, 2, NULL, 'SALIDA',  'MAYOR_EDAD',          NULL, now() - INTERVAL '1 hour',  'ONLINE'),
  (2, 2, 1,    'SALIDA',  'AUTORIZACION_PREVIA', NULL, now() - INTERVAL '30 minutes', 'OFFLINE_SYNC'),
  (4, 3, NULL, 'SALIDA',  'EXCEPCIONAL', 'Indisposición; jefatura avisa por teléfono a la familia', now() - INTERVAL '10 minutes', 'ONLINE');

-- 6. Importación de Séneca con una fila en cuarentena --------------------------
INSERT INTO importaciones (id, administrador_id, curso_academico_id, nombre_fichero, formato, estado,
                           total_filas, insertados, actualizados, iniciada_en, finalizada_en) VALUES
  (1, 1, 2, 'alumnado_2026_2027.csv', 'CSV', 'COMPLETADA_CON_AVISOS', 6, 4, 1,
   now() - INTERVAL '2 days', now() - INTERVAL '2 days' + INTERVAL '3 seconds');

INSERT INTO incidencias_importacion (importacion_id, numero_linea, tipo, mensaje, linea_original) VALUES
  (1, 6, 'SIN_FECHA_NACIMIENTO', 'Fila sin fecha de nacimiento: alumno marcado como menor por seguridad',
   '1000005;;Lucía;Peña Álvarez;;1º BACH B');

-- 7. Auditoría y carnets ----------------------------------------------------------
INSERT INTO registros_auditoria (usuario_id, accion, entidad, entidad_id, detalle, ip_origen) VALUES
  (1,    'IMPORTACION_SENECA', 'importaciones', 1, '6 filas, 1 incidencia', '10.0.0.10'),
  (3,    'SALIDA_EXCEPCIONAL', 'movimientos',   4, 'Salida excepcional de menor', '10.0.0.21'),
  (NULL, 'LOGIN_FALLIDO',      NULL,         NULL, 'Email inexistente', '10.0.0.99');

INSERT INTO emisiones_carnet (alumno_id, emitido_por_id, formato) VALUES (1, 1, 'PDF');

-- Reajusta las secuencias IDENTITY tras insertar ids explícitos.
SELECT setval(pg_get_serial_sequence('usuarios', 'id'),              (SELECT max(id) FROM usuarios));
SELECT setval(pg_get_serial_sequence('cursos_academicos', 'id'),     (SELECT max(id) FROM cursos_academicos));
SELECT setval(pg_get_serial_sequence('grupos', 'id'),                (SELECT max(id) FROM grupos));
SELECT setval(pg_get_serial_sequence('alumnos', 'id'),               (SELECT max(id) FROM alumnos));
SELECT setval(pg_get_serial_sequence('autorizaciones_salida', 'id'), (SELECT max(id) FROM autorizaciones_salida));
SELECT setval(pg_get_serial_sequence('importaciones', 'id'),         (SELECT max(id) FROM importaciones));

COMMIT;
