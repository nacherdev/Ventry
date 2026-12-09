-- =============================================================================
--  VENTRY · Verificación de la BD (evidencia de la Sesión 9)
--  Ejecutar tras DB/init.sql y DB/seed.sql:
--      psql -U <usuario> -d ventry_db -f DB/verify.sql
--  Cada prueba negativa se ejecuta en un SAVEPOINT y debe ser RECHAZADA.
-- =============================================================================
\pset pager off
\set ON_ERROR_STOP off
\set ON_ERROR_ROLLBACK on

\echo '== 1. Objetos creados =='
SELECT 'tablas' AS tipo, count(*) FROM information_schema.tables
 WHERE table_schema = 'public' AND table_type = 'BASE TABLE'
UNION ALL SELECT 'vistas', count(*) FROM information_schema.views WHERE table_schema = 'public'
UNION ALL SELECT 'enums',  count(*) FROM pg_type WHERE typtype = 'e' AND typnamespace = 'public'::regnamespace
UNION ALL SELECT 'indices', count(*) FROM pg_indexes WHERE schemaname = 'public'
UNION ALL SELECT 'fks', count(*) FROM information_schema.table_constraints
 WHERE constraint_schema = 'public' AND constraint_type = 'FOREIGN KEY'
UNION ALL SELECT 'checks', count(*) FROM pg_constraint
 WHERE contype = 'c' AND connamespace = 'public'::regnamespace;

\echo '== 2. Ficha de acceso calculada (Luz Verde / Luz Roja) =='
SELECT id, nombre_completo, edad, es_mayor_edad, estado_luz, grupo, curso_academico
  FROM v_alumnos_acceso ORDER BY id;

\echo '== 3. Búsqueda insensible a tildes y mayúsculas (RF-05): "MARTIN" =='
SELECT id, nombre_completo, estado_luz
  FROM v_alumnos_acceso
 WHERE f_unaccent(lower(nombre || ' ' || apellidos)) LIKE '%' || f_unaccent(lower('MARTIN')) || '%'
 ORDER BY apellidos, nombre LIMIT 20;

\echo '== 4. Observaciones vigentes (la caducada no aparece) =='
SELECT alumno_id, tipo, texto, fecha_fin FROM v_observaciones_vigentes;

\echo '== 5. Pruebas negativas (todas deben fallar) =='
BEGIN;
\echo '-- 5.1 Email duplicado (RF-02 regla 2)'
INSERT INTO usuarios (email, password_hash, nombre, apellidos, rol)
VALUES ('admin@ventry.edu', '$2a$10$abcdefghijklmnopqrstuv', 'X', 'Y', 'ROLE_ADMIN');

\echo '-- 5.2 Contraseña sin hash BCrypt (RNF-02)'
INSERT INTO usuarios (email, password_hash, nombre, apellidos, rol)
VALUES ('nuevo@ventry.edu', 'texto-plano', 'X', 'Y', 'ROLE_ADMIN');

\echo '-- 5.3 Herencia disjunta: un conserje (id 2) no puede ser también director'
INSERT INTO miembros_direccion (usuario_id, cargo) VALUES (2, 'DIRECTOR');

\echo '-- 5.4 Salida excepcional sin motivo (RF-09 regla 1)'
INSERT INTO movimientos (alumno_id, conserje_id, tipo, estado_autorizacion, fecha_hora)
VALUES (2, 2, 'SALIDA', 'EXCEPCIONAL', now());

\echo '-- 5.5 Solo los conserjes registran movimientos (usuario 4 es dirección)'
INSERT INTO movimientos (alumno_id, conserje_id, tipo, estado_autorizacion, fecha_hora)
VALUES (1, 4, 'ENTRADA', 'NO_REQUERIDA', now());

\echo '-- 5.6 Histórico inmutable: UPDATE y DELETE de movimientos (RF-09 regla 2)'
UPDATE movimientos SET tipo = 'ENTRADA' WHERE id = 2;
DELETE FROM movimientos WHERE id = 1;

\echo '-- 5.7 No se puede borrar un alumno con histórico (ON DELETE RESTRICT)'
DELETE FROM alumnos WHERE id = 1;

\echo '-- 5.8 Dos matrículas activas para el mismo alumno'
INSERT INTO matriculas (alumno_id, grupo_id) VALUES (1, 3);

\echo '-- 5.9 Dos cursos académicos vigentes'
INSERT INTO cursos_academicos (nombre, fecha_inicio, fecha_fin, vigente)
VALUES ('2027-2028', '2027-09-15', '2028-06-30', true);

\echo '-- 5.10 DNI con formato inválido'
UPDATE alumnos SET dni_nie = '1234' WHERE id = 2;
ROLLBACK;

\echo '== 6. Prueba positiva: borrar un usuario de dirección sin histórico arrastra su subclase (ON DELETE CASCADE) =='
BEGIN;
INSERT INTO usuarios (id, email, password_hash, nombre, apellidos, rol)
VALUES (99, 'temporal@ventry.edu', '$2a$10$abcdefghijklmnopqrstuv', 'Temp', 'Oral', 'ROLE_DIRECCION');
INSERT INTO miembros_direccion (usuario_id, cargo) VALUES (99, 'SECRETARIO');
DELETE FROM usuarios WHERE id = 99;
SELECT count(*) AS subclase_restante FROM miembros_direccion WHERE usuario_id = 99;
ROLLBACK;

\echo '== 7. Plan de ejecución de la búsqueda por QR (RNF-01) =='
SET enable_seqscan = off;   -- con 5 filas el planificador prefiere Seq Scan; se fuerza para mostrar el índice
EXPLAIN (COSTS OFF)
SELECT id FROM alumnos WHERE qr_token = (SELECT qr_token FROM alumnos WHERE id = 1);
EXPLAIN (COSTS OFF)
SELECT id FROM alumnos WHERE f_unaccent(lower(nombre || ' ' || apellidos)) LIKE '%martin%';
RESET enable_seqscan;
