# Diseño Técnico de Datos: VENTRY

**Proyecto:** VENTRY, control de acceso y salida del alumnado\
**Equipo:** Horsitos SL (2º DAW): Nacher, Julián, José Javier y David\
**Entrega:** Sesión 9, Diseño y creación de la base de datos\
**Fecha:** 09/12/2026\
**SGBD:** PostgreSQL 16 · **ORM:** Prisma 6 (backend Node.js 20 + Express, arquitectura de la Sesión 8)\
**Repositorio:** https://github.com/nacherdev/Ventry

| Artefacto | Ruta | Contenido |
|---|---|---|
| Script DDL completo | [`DB/init.sql`](../DB/init.sql) | DROP + CREATE de enums, tablas, restricciones, triggers, índices y vistas |
| Datos de ejemplo | [`DB/seed.sql`](../DB/seed.sql) | Datos ficticios para desarrollo y pruebas (plan RT-01) |
| Script de verificación | [`DB/verify.sql`](../DB/verify.sql) | Consultas de comprobación y pruebas negativas de integridad |
| Esquema del ORM | [`DB/schema.prisma`](../DB/schema.prisma) | Modelo Prisma equivalente, comentado |
| SQL generado por el ORM | [`DB/prisma_generated.sql`](../DB/prisma_generated.sql) | Volcado de `prisma migrate diff` (difiere del manual, ver §5.3) |
| Diagramas | [`DOCS/diagrams/`](diagrams/) | Código Mermaid de los tres diagramas |

---

## 1. Introducción: modelo de dominio

VENTRY es una aplicación web para la conserjería de un centro educativo. Importa el censo del alumnado desde **Séneca**, decide al momento si un alumno es **mayor de edad (Luz Verde)** o **menor (Luz Roja)** y registra de forma **inmutable** cada entrada y salida, aplicando la minimización de datos que exige el RGPD/LOPD para los menores.

El dominio se organiza en cinco bloques, que corresponden a los módulos de la ERS:

1. **Personal y seguridad (RF-01, RF-02).** El `USUARIO` es la superclase de una jerarquía de herencia **total y disjunta** con tres subclases: `ADMINISTRADOR`, `CONSERJE` y `MIEMBRO_DIRECCION`. Cada subclase corresponde a un rol RBAC (`ROLE_ADMIN`, `ROLE_CONSERJE`, `ROLE_DIRECCION`) y tiene atributos propios.
2. **Organización académica.** Un `CURSO_ACADEMICO` (solo uno vigente a la vez) organiza `GRUPO`s. Un `ALUMNO` se matricula en distintos grupos a lo largo de los cursos, así que la relación Alumno–Grupo es **N:M**, resuelta con `MATRICULA`.
3. **Ingesta de Séneca (RF-03, RF-04).** Cada `IMPORTACION` lanzada por un administrador guarda su resumen. Las filas defectuosas van a cuarentena en `INCIDENCIA_IMPORTACION` sin detener la carga.
4. **Ficha y control de acceso (RF-05 a RF-10).** Cada `MOVIMIENTO` (entrada o salida) lo valida un `CONSERJE` y declara su base legal: mayor de edad, `AUTORIZACION_SALIDA` previa del tutor legal o salida excepcional con motivo. Las `OBSERVACION`es (contrato laboral, convalidaciones…) tienen vigencia temporal.
5. **Trazabilidad (RNF-03, RF-08, RF-11).** `REGISTRO_AUDITORIA` (inmutable) guarda las acciones críticas. `EMISION_CARNET` guarda los carnets QR generados. `client_uuid` y `fecha_hora` en `MOVIMIENTO` permiten sincronizar la cola del modo sin conexión sin duplicar registros y conservando la hora real.

**Coherencia con la arquitectura de 4 capas (Sesión 8).** Este modelo vive en la **capa 3 (Persistencia)**, en el contenedor `ventry_db` (`postgres:16-alpine`). La capa 2 accede a él exclusivamente a través de los *Repositories* con Prisma Client (`DB/schema.prisma`). Los datos sensibles (`fecha_nacimiento`, `dni_nie`, `qr_token`) nunca salen de la API: los DTO solo exponen el estado calculado (`VERDE`/`ROJO`), tal y como se definió en el patrón P-03.

> **Nota de cambio respecto al ERS (Hito 2).** El ERS indicaba MySQL 8. En la Sesión 8 el equipo fijó el stack definitivo en **PostgreSQL 16 + Prisma**, y este diseño lo sigue. Además, PostgreSQL aporta `ENUM` nativos, índices parciales, `pg_trgm` y `unaccent`, que se usan en RF-05.

---

## 2. Diagrama E/R Extendido

### 2.1 Modelo completo (entidades, atributos, PK/FK y cardinalidades)

![Diagrama E/R extendido de VENTRY](img/er_extendido.png)

*Notación pata de gallo: `||` = exactamente uno, `|o` = cero o uno, `o{` = cero o muchos. El lado con `|`/`||` indica participación total (obligatoria) y el lado con `o`, participación parcial (opcional).*

<details>
<summary>Código Mermaid del diagrama E/R (DOCS/diagrams/er_extendido.mmd)</summary>

```mermaid
erDiagram
    USUARIO {
        int id PK
        string email UK "único, minúsculas"
        string password_hash "BCrypt"
        string nombre
        string apellidos
        enum rol "discriminador"
        boolean activo
        datetime ultimo_acceso
        datetime created_at
    }
    ADMINISTRADOR {
        int usuario_id PK,FK
        boolean es_superadmin
    }
    CONSERJE {
        int usuario_id PK,FK
        enum turno "MANANA, TARDE, PARTIDO"
        string punto_acceso
    }
    MIEMBRO_DIRECCION {
        int usuario_id PK,FK
        enum cargo "DIRECTOR, JEFE_ESTUDIOS..."
    }
    CURSO_ACADEMICO {
        int id PK
        string nombre UK "2026-2027"
        date fecha_inicio
        date fecha_fin
        boolean vigente "solo uno"
    }
    GRUPO {
        int id PK
        int curso_academico_id FK
        string nombre "2º DAW A"
        string ensenanza
        int nivel
    }
    ALUMNO {
        int id PK
        string nia UK "clave Séneca"
        string dni_nie UK "opcional"
        string nombre
        string apellidos
        date fecha_nacimiento "edad derivada"
        string foto_path
        uuid qr_token UK "opaco"
        boolean activo
    }
    MATRICULA {
        int id PK
        int alumno_id FK
        int grupo_id FK
        enum estado "ACTIVA, BAJA"
        date fecha_alta
        date fecha_baja
    }
    OBSERVACION {
        int id PK
        int alumno_id FK
        int autor_id FK
        enum tipo
        string texto
        boolean sensible
        date fecha_inicio
        date fecha_fin "NULL = permanente"
    }
    AUTORIZACION_SALIDA {
        int id PK
        int alumno_id FK
        int registrada_por_id FK
        enum tipo "PERMANENTE, PUNTUAL"
        string tutor_legal
        string motivo
        date fecha_inicio
        date fecha_fin
        time hora_desde
        time hora_hasta
        datetime revocada_en
    }
    MOVIMIENTO {
        bigint id PK
        int alumno_id FK
        int conserje_id FK
        int autorizacion_id FK "opcional"
        enum tipo "ENTRADA, SALIDA"
        enum estado_autorizacion
        string motivo_excepcion
        string observacion_puntual
        datetime fecha_hora "momento real"
        datetime registrado_en
        enum origen "ONLINE, OFFLINE_SYNC"
        uuid client_uuid UK
    }
    IMPORTACION {
        int id PK
        int administrador_id FK
        int curso_academico_id FK
        string nombre_fichero
        enum formato "CSV, XML"
        enum estado
        int total_filas
        int insertados
        int actualizados
        datetime iniciada_en
        datetime finalizada_en
    }
    INCIDENCIA_IMPORTACION {
        int id PK
        int importacion_id FK
        int numero_linea
        enum tipo
        string mensaje
        text linea_original
    }
    REGISTRO_AUDITORIA {
        bigint id PK
        int usuario_id FK "NULL si login fallido"
        enum accion
        string entidad
        bigint entidad_id
        string detalle
        inet ip_origen
        datetime created_at
    }
    EMISION_CARNET {
        int id PK
        int alumno_id FK
        int emitido_por_id FK
        enum formato "PDF, PNG"
        datetime emitido_en
    }

    %% Jerarquía de herencia (total y disjunta)
    USUARIO ||--o| ADMINISTRADOR : "es un"
    USUARIO ||--o| CONSERJE : "es un"
    USUARIO ||--o| MIEMBRO_DIRECCION : "es un"

    %% Organización académica
    CURSO_ACADEMICO ||--o{ GRUPO : organiza
    ALUMNO ||--o{ MATRICULA : "se matricula"
    GRUPO ||--o{ MATRICULA : agrupa

    %% Ficha del alumno
    ALUMNO ||--o{ OBSERVACION : tiene
    USUARIO ||--o{ OBSERVACION : redacta
    ALUMNO ||--o{ AUTORIZACION_SALIDA : recibe
    USUARIO ||--o{ AUTORIZACION_SALIDA : registra

    %% Control de accesos
    ALUMNO ||--o{ MOVIMIENTO : realiza
    CONSERJE ||--o{ MOVIMIENTO : valida
    AUTORIZACION_SALIDA |o--o{ MOVIMIENTO : ampara

    %% Ingesta de Séneca
    ADMINISTRADOR ||--o{ IMPORTACION : lanza
    CURSO_ACADEMICO ||--o{ IMPORTACION : carga
    IMPORTACION ||--o{ INCIDENCIA_IMPORTACION : "pone en cuarentena"

    %% Auditoría y carnets
    USUARIO |o--o{ REGISTRO_AUDITORIA : genera
    ALUMNO ||--o{ EMISION_CARNET : obtiene
    ADMINISTRADOR ||--o{ EMISION_CARNET : emite
```
</details>

### 2.2 Jerarquía de generalización de usuarios

![Jerarquía de herencia de USUARIO](img/herencia.png)

| Propiedad | Valor | Cómo se garantiza en la BD |
|---|---|---|
| **Disjunta (d)** | Un usuario pertenece a una sola subclase | Cada subclase repite el discriminador `rol` con un `CHECK` de valor fijo (p. ej. `rol = 'ROLE_CONSERJE'`) y una **FK compuesta** `(usuario_id, rol) → usuarios(id, rol)`. Un conserje no puede insertarse en `miembros_direccion` porque `(id, 'ROLE_DIRECCION')` no existe en `usuarios` (probado en §5.2, prueba 5.3). |
| **Total** | Todo usuario es de algún tipo | El servicio `usuario.service` crea la fila de `usuarios` y la de su subclase en la misma `prisma.$transaction`. |
| Atributos comunes | id, email, password_hash, nombre, apellidos, rol, activo, ultimo_acceso | En la superclase `usuarios`. |
| Atributos propios | `es_superadmin` · `turno`, `punto_acceso` · `cargo` | En cada subclase. |

<details>
<summary>Código Mermaid de la jerarquía (DOCS/diagrams/herencia.mmd)</summary>

```mermaid
flowchart TB
    U["<b>USUARIO</b><br/>(superclase)<br/><u>id</u>, email, password_hash,<br/>nombre, apellidos, rol, activo,<br/>ultimo_acceso, created_at"]
    D(("d"))
    A["<b>ADMINISTRADOR</b><br/>es_superadmin"]
    C["<b>CONSERJE</b><br/>turno, punto_acceso"]
    M["<b>MIEMBRO_DIRECCION</b><br/>cargo"]
    U ===|"participación total"| D
    D -->|"rol = ROLE_ADMIN"| A
    D -->|"rol = ROLE_CONSERJE"| C
    D -->|"rol = ROLE_DIRECCION"| M
    classDef ent fill:#eef4ff,stroke:#2b4a8b,stroke-width:1.5px,color:#111;
    classDef circ fill:#fff,stroke:#2b4a8b,stroke-width:2px,color:#111;
    class U,A,C,M ent;
    class D circ;
```
</details>

### 2.3 Relaciones, cardinalidad y participación

| Relación | Entidades | Cardinalidad | Participación | Regla de negocio |
|---|---|---|---|---|
| es un | USUARIO – ADMINISTRADOR/CONSERJE/MIEMBRO_DIRECCION | 1 : 0..1 | Total y disjunta | Jerarquía RBAC (RF-02) |
| organiza | CURSO_ACADEMICO – GRUPO | 1 : N | Grupo total, curso parcial | Los grupos se crean por curso académico |
| se matricula | ALUMNO – GRUPO (vía MATRICULA) | **N : M** | Parcial en ambos lados | Histórico de grupos. Solo 1 matrícula activa por alumno |
| tiene | ALUMNO – OBSERVACION | 1 : N | Observación total | RF-10 |
| redacta | USUARIO – OBSERVACION | 1 : N | Observación total | Solo admin/dirección (RF-10 regla 1) |
| recibe / registra | ALUMNO, USUARIO – AUTORIZACION_SALIDA | 1 : N | Autorización total | Autorización paterna para salidas de menores (RF-09) |
| realiza | ALUMNO – MOVIMIENTO | 1 : N | Movimiento total | RF-09 |
| valida | CONSERJE – MOVIMIENTO | 1 : N | Movimiento total | Solo conserjes registran movimientos |
| ampara | AUTORIZACION_SALIDA – MOVIMIENTO | 0..1 : N | Parcial en ambos lados | Obligatoria solo si `estado_autorizacion = AUTORIZACION_PREVIA` |
| lanza / carga | ADMINISTRADOR, CURSO_ACADEMICO – IMPORTACION | 1 : N | Importación total | RF-03 |
| pone en cuarentena | IMPORTACION – INCIDENCIA_IMPORTACION | 1 : N | Incidencia total (dependencia de existencia) | RF-04 |
| genera | USUARIO – REGISTRO_AUDITORIA | 0..1 : N | Parcial | `NULL` solo en `LOGIN_FALLIDO` de un email inexistente |
| obtiene / emite | ALUMNO, ADMINISTRADOR – EMISION_CARNET | 1 : N | Emisión total | RF-08 |

---

## 3. Transformación al Modelo Relacional y Normalización

### 3.1 Reglas de transformación aplicadas

| Regla (apuntes §2) | Aplicación en VENTRY |
|---|---|
| **Entidad fuerte → tabla** | `usuarios`, `cursos_academicos`, `grupos`, `alumnos`, `observaciones`, `autorizaciones_salida`, `movimientos`, `importaciones`, `registros_auditoria`, `emisiones_carnet` |
| **1:N → FK en el lado N** | `grupos.curso_academico_id`, `movimientos.alumno_id`, `movimientos.conserje_id`, `importaciones.administrador_id`, etc. (19 FK en total) |
| **N:M → tabla intermedia** | `matriculas (alumno_id FK, grupo_id FK)` con `UNIQUE (alumno_id, grupo_id)` y atributos propios de la relación (`estado`, `fecha_alta`, `fecha_baja`) |
| **Generalización → Tabla por Subclase** | `administradores`, `conserjes`, `miembros_direccion`: su PK `usuario_id` es también FK a `usuarios.id`, con `ON DELETE CASCADE` |
| **Entidad débil / dependiente** | `incidencias_importacion` solo existe dentro de una importación (`ON DELETE CASCADE`) |
| **Atributo derivado → no se almacena** | `edad`, `es_mayor_edad` y `estado_luz` se calculan en la vista `v_alumnos_acceso` |

**¿Por qué Tabla por Subclase?** Se descartó *tabla única* (columnas `turno`, `cargo`, `es_superadmin` casi siempre `NULL` y sin poder exigir `NOT NULL` por tipo) y *tabla por clase concreta* (el email único y las FK genéricas a "cualquier usuario" desde `observaciones` o `registros_auditoria` serían imposibles). Con tabla por subclase, las FK pueden apuntar a la superclase (`observaciones.autor_id → usuarios`) o a una subclase concreta (`movimientos.conserje_id → conserjes`, `importaciones.administrador_id → administradores`). Así la base de datos impide, por ejemplo, que un usuario de dirección registre un movimiento.

### 3.2 Esquema relacional resultante

Notación: **PK** subrayada en negrita, *FK* en cursiva (→ tabla referenciada). UQ = único.

- **usuarios** (**<u>id</u>**, email UQ, password_hash, nombre, apellidos, rol, activo, ultimo_acceso, created_at, updated_at)  ·  UQ(id, rol)
- **administradores** (**<u>*usuario_id*</u>** → usuarios, rol, es_superadmin)
- **conserjes** (**<u>*usuario_id*</u>** → usuarios, rol, turno, punto_acceso)
- **miembros_direccion** (**<u>*usuario_id*</u>** → usuarios, rol, cargo)
- **cursos_academicos** (**<u>id</u>**, nombre UQ, fecha_inicio, fecha_fin, vigente)
- **grupos** (**<u>id</u>**, *curso_academico_id* → cursos_academicos, nombre, ensenanza, nivel)  ·  UQ(curso_academico_id, nombre)
- **alumnos** (**<u>id</u>**, nia UQ, dni_nie UQ, nombre, apellidos, fecha_nacimiento, foto_path, qr_token UQ, activo, created_at, updated_at)
- **matriculas** (**<u>id</u>**, *alumno_id* → alumnos, *grupo_id* → grupos, estado, fecha_alta, fecha_baja)  ·  UQ(alumno_id, grupo_id)
- **observaciones** (**<u>id</u>**, *alumno_id* → alumnos, *autor_id* → usuarios, tipo, texto, sensible, fecha_inicio, fecha_fin, created_at, updated_at)
- **autorizaciones_salida** (**<u>id</u>**, *alumno_id* → alumnos, *registrada_por_id* → usuarios, tipo, tutor_legal, motivo, fecha_inicio, fecha_fin, hora_desde, hora_hasta, revocada_en, created_at)
- **movimientos** (**<u>id</u>**, *alumno_id* → alumnos, *conserje_id* → conserjes, *autorizacion_id* → autorizaciones_salida, tipo, estado_autorizacion, motivo_excepcion, observacion_puntual, fecha_hora, registrado_en, origen, client_uuid UQ)
- **importaciones** (**<u>id</u>**, *administrador_id* → administradores, *curso_academico_id* → cursos_academicos, nombre_fichero, formato, estado, total_filas, insertados, actualizados, iniciada_en, finalizada_en)
- **incidencias_importacion** (**<u>id</u>**, *importacion_id* → importaciones, numero_linea, tipo, mensaje, linea_original)  ·  UQ(importacion_id, numero_linea, tipo)
- **registros_auditoria** (**<u>id</u>**, *usuario_id* → usuarios, accion, entidad, entidad_id, detalle, ip_origen, created_at)
- **emisiones_carnet** (**<u>id</u>**, *alumno_id* → alumnos, *emitido_por_id* → administradores, formato, emitido_en)
- **system_status** (**<u>id</u>**, message, created_at): tabla técnica del *health check* de la PoC (Sesión 8)

**Vistas:** `v_alumnos_acceso` (ficha con edad y Luz Verde/Roja calculadas) y `v_observaciones_vigentes` (oculta las caducadas, RF-10 regla 2).

### 3.3 Acciones referenciales (ON DELETE)

| Tipo de dependencia | Acción | Tablas |
|---|---|---|
| La fila hija no tiene sentido sin el padre | `CASCADE` | subclases → `usuarios`; `matriculas`, `observaciones`, `autorizaciones_salida`, `emisiones_carnet` → `alumnos`; `incidencias_importacion` → `importaciones` |
| Trazabilidad legal: no se puede perder el histórico | `RESTRICT` | `movimientos` → `alumnos`/`conserjes`/`autorizaciones_salida`; `registros_auditoria` → `usuarios`; autores de observaciones y autorizaciones |
| Catálogos estructurales | `RESTRICT` | `grupos` → `cursos_academicos`; `matriculas` → `grupos`; `importaciones` → `administradores`/`cursos_academicos` |

En la práctica, ni alumnos ni usuarios se borran físicamente: se desactivan (`activo = false`). El `RESTRICT` es la red de seguridad que impide perder el histórico de salidas por error (prueba 5.7).

### 3.4 Justificación de la Tercera Forma Normal (3FN)

**1FN: valores atómicos y sin grupos repetitivos.**
- Ninguna columna guarda listas. Los grupos de un alumno no son una columna `grupos = "1º DAW, 2º DAW"`: van en filas de `matriculas`. Las observaciones, autorizaciones y movimientos son filas de su propia tabla.
- Nombre y apellidos están separados para poder buscar y ordenar (índice `(apellidos, nombre)`).
- `incidencias_importacion.linea_original` guarda la línea cruda del fichero como **texto opaco de evidencia**. No se consulta por partes y no contiene datos que el modelo use. Los datos válidos de esa fila, si se corrigen, entran por el flujo normal a `alumnos`.
- Todas las tablas tienen PK.

**2FN: sin dependencias parciales.**
- Todas las tablas tienen una **PK simple** (`id` sustituto o `usuario_id`), así que no puede haber dependencias de una parte de la clave.
- En la tabla intermedia `matriculas`, la clave candidata natural es `(alumno_id, grupo_id)`. Sus atributos (`estado`, `fecha_alta`, `fecha_baja`) describen **la matrícula concreta** y dependen de la pareja completa, no solo del alumno ni solo del grupo.
- En `incidencias_importacion`, `mensaje` y `linea_original` dependen de la clave candidata completa `(importacion_id, numero_linea, tipo)`.

**3FN: sin dependencias transitivas.** Para cada caso en el que podría aparecer una dependencia transitiva, la decisión de diseño fue:

| Riesgo de dependencia transitiva | Decisión |
|---|---|
| `movimiento → alumno_id → nombre, curso` | `movimientos` solo guarda `alumno_id`. Nombre y grupo se obtienen por JOIN (igual que `nombre_cliente` en el ejemplo de los apuntes). |
| `alumno → grupo → curso_academico` | `alumnos` **no** tiene columna `curso` ni `grupo`. `matriculas → grupos → cursos_academicos`. El curso académico no se repite en `matriculas` porque ya depende del grupo. |
| `alumno → fecha_nacimiento → es_mayor_edad / edad` | **No se almacenan.** Además de transitivas, dependen de la fecha actual: un `es_mayor_edad` guardado sería incorrecto el día que el alumno cumple 18 años (anomalía de actualización). Se calculan en `v_alumnos_acceso`. |
| `usuario → rol → permisos` | Los permisos no se modelan en tablas: el rol es un `ENUM` y las reglas RBAC viven en el middleware `requireRole`. |
| `importacion → errores` | No hay columna `errores`: se cuenta en `incidencias_importacion` (evita un contador desincronizado). |
| `movimiento → estado_autorizacion → autorizacion_excepcional` | No hay booleano `autorizacion_excepcional` (aparece en el RF-09): equivale a `estado_autorizacion = 'EXCEPCIONAL'`, así que guardarlo sería redundante. |
| Repetir `rol` en las subclases | No es una dependencia transitiva: en cada subclase `rol` es **constante** (CHECK de valor fijo) y forma parte de la FK compuesta. Su único fin es garantizar la disyunción de la jerarquía. |

**Desnormalizaciones conscientes (no rompen la 3FN):**
- `movimientos.fecha_hora` y `registrado_en` son dos hechos distintos: el momento real de la salida y el momento en que llegó al servidor (RF-11, modo sin conexión).
- `importaciones.insertados`, `actualizados` y `total_filas` son la **foto del resultado** de la carga (RF-03, salida). Dependen solo de la PK y no se pueden recalcular más tarde, porque el censo cambia después.

Por tanto, en todas las tablas cada atributo no clave depende **de la clave, de toda la clave y nada más que de la clave**: el esquema está en **3FN**. Además, en todas las tablas el único determinante de cada dependencia funcional es una clave candidata (por ejemplo `id`, `nia`, `dni_nie` o `qr_token` en `alumnos`), así que el esquema cumple también la FNBC.

---

## 4. Diccionario de Datos

### 4.1 Tipos enumerados (`CREATE TYPE … AS ENUM`)

| Enum | Valores | Uso |
|---|---|---|
| `rol_usuario` | ROLE_ADMIN, ROLE_CONSERJE, ROLE_DIRECCION | Discriminador de la jerarquía y rol del JWT |
| `turno_conserje` | MANANA, TARDE, PARTIDO | `conserjes.turno` |
| `cargo_direccion` | DIRECTOR, VICEDIRECTOR, JEFE_ESTUDIOS, SECRETARIO | `miembros_direccion.cargo` |
| `estado_matricula` | ACTIVA, BAJA | `matriculas.estado` |
| `tipo_autorizacion` | PERMANENTE, PUNTUAL | `autorizaciones_salida.tipo` |
| `tipo_observacion` | CONTRATO_LABORAL, CONVALIDACION, EXCEPCION_HORARIA, OTRA | `observaciones.tipo` |
| `tipo_movimiento` | ENTRADA, SALIDA | `movimientos.tipo` |
| `estado_autorizacion_mov` | NO_REQUERIDA, MAYOR_EDAD, AUTORIZACION_PREVIA, EXCEPCIONAL, DENEGADA | Base legal del movimiento |
| `origen_movimiento` | ONLINE, OFFLINE_SYNC | RF-11 |
| `formato_importacion` | CSV, XML | RF-03 |
| `estado_importacion` | EN_PROCESO, COMPLETADA, COMPLETADA_CON_AVISOS, FALLIDA | RF-03/RF-04 |
| `tipo_incidencia` | SIN_FECHA_NACIMIENTO, SIN_IDENTIFICADOR, FORMATO_INVALIDO, DUPLICADO_EN_FICHERO | RF-04 |
| `formato_carnet` | PDF, PNG | RF-08 |
| `accion_auditoria` | LOGIN_OK, LOGIN_FALLIDO, USUARIO_CREADO/MODIFICADO/DESACTIVADO, IMPORTACION_SENECA, SALIDA_EXCEPCIONAL, OBSERVACION_CREADA/MODIFICADA, AUTORIZACION_REGISTRADA/REVOCADA, CARNET_GENERADO | RNF-03 |

### 4.2 Tablas principales y columnas críticas

**`usuarios`**: personal autorizado (superclase).

| Columna | Tipo | Restricciones | Descripción |
|---|---|---|---|
| id | INTEGER IDENTITY | PK | Identificador incluido en el JWT |
| email | VARCHAR(255) | NOT NULL, UNIQUE, CHECK minúsculas y formato | Login; duplicado → HTTP 409 (RF-02) |
| password_hash | VARCHAR(255) | NOT NULL, CHECK `^\$2[aby]\$\d{2}\$` | Solo admite hashes BCrypt (RNF-02) |
| rol | rol_usuario | NOT NULL, UQ(id, rol) | Discriminador y rol RBAC |
| activo | BOOLEAN | NOT NULL DEFAULT true | Baja lógica; el login exige `activo = true` (RF-01) |

**`alumnos`**: censo importado de Séneca.

| Columna | Tipo | Restricciones | Descripción |
|---|---|---|---|
| nia | VARCHAR(20) | NOT NULL, UNIQUE, CHECK numérico | Clave natural del *upsert* de Séneca (RF-03) |
| dni_nie | VARCHAR(9) | UNIQUE, CHECK formato DNI/NIE | Opcional (muchos menores no lo tienen) |
| fecha_nacimiento | DATE | CHECK > 1900-01-01, admite NULL | **Sensible**: no sale de la API. NULL → siempre Luz Roja (RF-04) |
| foto_path | VARCHAR(255) | | Ruta en el volumen de fotos; solo se muestra a mayores de edad (RF-06) |
| qr_token | UUID | NOT NULL, UNIQUE, DEFAULT `gen_random_uuid()` | Identificador opaco del QR, sin datos personales (RF-07, RF-08) |
| activo | BOOLEAN | NOT NULL DEFAULT true | Alumno dado de baja → QR responde 404 (RF-07) |

**`matriculas`**: tabla intermedia N:M Alumno–Grupo.

| Columna | Tipo | Restricciones | Descripción |
|---|---|---|---|
| alumno_id, grupo_id | INTEGER | FK, UQ(alumno_id, grupo_id) | Pareja de la relación N:M |
| estado | estado_matricula | Índice único parcial `WHERE estado = 'ACTIVA'` | Solo una matrícula activa por alumno |
| fecha_baja | DATE | CHECK coherente con `estado` | Obligatoria si `BAJA` y nunca anterior al alta |

**`movimientos`**: histórico **inmutable** de entradas y salidas (RF-09).

| Columna | Tipo | Restricciones | Descripción |
|---|---|---|---|
| id | BIGINT IDENTITY | PK | Tabla de crecimiento continuo |
| conserje_id | INTEGER | FK → `conserjes` | Solo un conserje puede registrar movimientos |
| tipo / estado_autorizacion | ENUM | CHECK: ENTRADA ⇔ NO_REQUERIDA | Base legal de cada salida |
| autorizacion_id | INTEGER | FK, CHECK: obligatorio ⇔ AUTORIZACION_PREVIA | Autorización paterna que ampara la salida |
| motivo_excepcion | VARCHAR(300) | CHECK: obligatorio (≥ 10 caracteres) ⇔ EXCEPCIONAL | RF-09 regla 1 |
| fecha_hora | TIMESTAMPTZ | NOT NULL, CHECK ≤ registrado_en + 5 min | Momento real; se conserva en el modo sin conexión (RF-11) |
| client_uuid | UUID | UNIQUE | Idempotencia: reenviar la cola sin conexión no duplica salidas |
| (trigger) | | `trg_movimientos_inmutable` | Bloquea UPDATE, DELETE y TRUNCATE (RF-09 regla 2) |

**`observaciones`**: notas sobre el alumno (RF-10).

| Columna | Tipo | Restricciones | Descripción |
|---|---|---|---|
| autor_id | INTEGER | FK → usuarios, RESTRICT | Admin o dirección (RBAC en la capa de servicio) |
| sensible | BOOLEAN | DEFAULT true | Oculta en la vista rápida de menores (RF-06) |
| fecha_inicio / fecha_fin | DATE | CHECK fin ≥ inicio | `fecha_fin` NULL = permanente; caducadas fuera de `v_observaciones_vigentes` |

**`autorizaciones_salida`**: autorización previa del tutor legal.

| Columna | Tipo | Restricciones | Descripción |
|---|---|---|---|
| tipo | tipo_autorizacion | CHECK: PUNTUAL ⇒ `fecha_fin` obligatoria | Permanente o para un día/rango |
| hora_desde / hora_hasta | TIME | CHECK: ambas o ninguna, y hasta > desde | Franja horaria opcional |
| revocada_en | TIMESTAMPTZ | | Revocación sin borrar (se conserva la trazabilidad) |

**`importaciones`** / **`incidencias_importacion`**: ingesta de Séneca (RF-03, RF-04).

| Columna | Tipo | Restricciones | Descripción |
|---|---|---|---|
| administrador_id | INTEGER | FK → `administradores` | Solo un administrador importa |
| total_filas, insertados, actualizados | INTEGER | CHECK ≥ 0 e insertados + actualizados ≤ total | Resumen devuelto al administrador |
| finalizada_en | TIMESTAMPTZ | CHECK coherente con `estado` | NULL mientras está `EN_PROCESO` |
| incidencias.tipo / numero_linea | ENUM / INTEGER | UQ(importacion_id, numero_linea, tipo) | Cuarentena: la carga continúa con el resto |

**`registros_auditoria`**: acciones críticas (RNF-03), **inmutable**.

| Columna | Tipo | Restricciones | Descripción |
|---|---|---|---|
| usuario_id | INTEGER | FK, CHECK: NULL solo si LOGIN_FALLIDO | Quién hizo la acción |
| entidad / entidad_id | VARCHAR / BIGINT | CHECK: ambas o ninguna | Fila afectada |
| ip_origen | INET | | IP de la tablet o puesto |

### 4.3 Índices de rendimiento (RNF-01: p95 < 200 ms)

| Índice | Tipo | Consulta que acelera |
|---|---|---|
| `uq_alumnos_qr_token`, `uq_alumnos_nia`, `uq_alumnos_dni_nie` | B-tree único | Escaneo QR y búsqueda exacta (RF-05, RF-07) |
| `idx_alumnos_nombre_completo_trgm` | **GIN `pg_trgm` sobre `f_unaccent(lower(nombre ‖ ' ' ‖ apellidos))`** | Búsqueda parcial sin distinguir tildes ni mayúsculas (RF-05 regla 1) |
| `idx_alumnos_apellidos_nombre` | B-tree compuesto | Orden alfabético del listado |
| `idx_movimientos_alumno_fecha` | B-tree (alumno_id, fecha_hora DESC) | Histórico de la ficha del alumno |
| `idx_movimientos_fecha`, `idx_movimientos_excepcionales` (parcial) | B-tree | Informes de dirección |
| `idx_observaciones_alumno_vigencia`, `idx_autorizaciones_alumno_vigencia` (parcial) | B-tree compuesto | Observaciones y autorizaciones vigentes al abrir la ficha |
| `uq_cursos_academicos_vigente`, `uq_matriculas_una_activa` | Único **parcial** | Reglas de negocio ("solo uno vigente/activo") |
| Un índice por cada FK no cubierta | B-tree | JOIN y comprobación de `ON DELETE` (PostgreSQL no indexa las FK automáticamente) |

---

## 5. Evidencia de Implementación SQL

### 5.1 Script y forma de ejecución

- Script completo: **[`DB/init.sql`](../DB/init.sql)** (PostgreSQL 16). Contiene, por este orden: `DROP … IF EXISTS` de vistas, tablas, funciones y tipos; extensiones `unaccent` y `pg_trgm`; 14 `CREATE TYPE … AS ENUM`; 16 `CREATE TABLE` con `PRIMARY KEY`, `FOREIGN KEY … ON DELETE`, `NOT NULL`, `UNIQUE` y `CHECK`; triggers de `updated_at` e inmutabilidad; índices; vistas.
- Se ejecuta en **una sola transacción** (`BEGIN … COMMIT` con `ON_ERROR_STOP`): o se crea todo o no se crea nada. Al empezar con `DROP … IF EXISTS`, se puede relanzar las veces que haga falta (plan de contingencia RT-01).

```bash
# Dentro del contenedor de la BD (docker compose up -d database)
docker compose exec -T database psql -U "$DB_USER" -d "$DB_NAME" -v ON_ERROR_STOP=1 < DB/init.sql
docker compose exec -T database psql -U "$DB_USER" -d "$DB_NAME" -v ON_ERROR_STOP=1 < DB/seed.sql
docker compose exec -T database psql -U "$DB_USER" -d "$DB_NAME" < DB/verify.sql
```

### 5.2 Capturas de la ejecución en PostgreSQL 16.15

**Creación de la base de datos y de los datos de ejemplo** (el script se ejecutó dos veces seguidas sin errores para comprobar que se puede relanzar):

![Ejecución de init.sql y seed.sql](img/evidencia_init.png)

**Objetos creados y consultas de comprobación:** 16 tablas, 2 vistas, 14 enums, 52 índices, 19 FK y 28 CHECK. La Luz Verde/Roja se calcula al vuelo (la alumna sin fecha de nacimiento sale en ROJO) y la búsqueda "MARTIN" encuentra "Martínez" y "Martín":

![Consultas de verificación](img/evidencia_consultas.png)

**Integridad:** las 10 pruebas negativas de `DB/verify.sql` son rechazadas por la base de datos, y no por el código de la aplicación:

![Restricciones rechazando datos inválidos](img/evidencia_restricciones.png)

El mismo script comprueba también que `ON DELETE CASCADE` elimina la subclase al borrar un usuario, y que las búsquedas por QR y por nombre usan los índices (`Index Scan using uq_alumnos_qr_token`, `Bitmap Index Scan on idx_alumnos_nombre_completo_trgm`).

### 5.3 Relación con el ORM (Prisma)

El backend de la Sesión 8 usa **Prisma**, así que se entregan también:

- **[`DB/schema.prisma`](../DB/schema.prisma)**: el modelo comentado (modelos en PascalCase y campos en camelCase, con `@map` a los nombres en snake_case). Se comprobó con `prisma validate` y con `prisma migrate diff --from-url <BD creada con init.sql> --to-schema-datamodel DB/schema.prisma`, que devuelve **una migración vacía**: Prisma y el script manual describen las mismas tablas, columnas, tipos, PK, FK (con sus `ON DELETE`/`ON UPDATE`), únicos e índices.
- **[`DB/prisma_generated.sql`](../DB/prisma_generated.sql)**: el SQL que Prisma genera por sí solo. **Difiere** del manual porque Prisma no sabe expresar: los 28 `CHECK`, los triggers (inmutabilidad y `updated_at`), las vistas, los índices únicos parciales, el índice GIN de trigramas, la función `f_unaccent` ni los `COMMENT ON`.

Cuando el modelo se lleve al backend (Sprint 2), la migración de Prisma se creará con `prisma migrate dev --create-only` y se le añadirá a mano ese bloque de `init.sql` (secciones 1, 12, 13 y 14 y los `CHECK`). Es el procedimiento que recomienda Prisma para las restricciones que no soporta.

### 5.4 Trazabilidad Requisitos → Base de Datos

| Requisito | Soporte en la base de datos |
|---|---|
| RF-01 Login JWT | `usuarios.email` UQ, `password_hash` BCrypt (CHECK), `activo`, `rol` |
| RF-02 Gestión de usuarios / RBAC | Jerarquía `usuarios` → subclases; email UNIQUE (409) |
| RF-03 Importación Séneca | `importaciones`; `alumnos.nia` UNIQUE para el *upsert*; `matriculas` |
| RF-04 Cuarentena | `incidencias_importacion`; `fecha_nacimiento` NULL ⇒ ROJO en `v_alumnos_acceso` |
| RF-05 Búsqueda rápida | Índice GIN trigramas + `unaccent`; índices únicos de NIA/DNI |
| RF-06 Luz Verde/Roja y privacidad | `v_alumnos_acceso.estado_luz`; `observaciones.sensible`; `foto_path` |
| RF-07 Lectura QR | `alumnos.qr_token` UUID UNIQUE; `activo`; matrícula en curso vigente |
| RF-08 Carnets QR | `qr_token` opaco; `emisiones_carnet` |
| RF-09 Registro de movimientos | `movimientos` + CHECK de base legal + trigger de inmutabilidad; `autorizaciones_salida` |
| RF-10 Observaciones | `observaciones` con vigencia; `v_observaciones_vigentes` |
| RF-11 Modo sin conexión | `movimientos.fecha_hora` (hora real), `origen`, `client_uuid` UNIQUE (idempotencia) |
| RNF-01 Rendimiento | Índices de §4.3 (comprobados con `EXPLAIN`) |
| RNF-02 Seguridad | CHECK BCrypt; credenciales solo en `.env` |
| RNF-03 RGPD | Edad no almacenada ni expuesta; `registros_auditoria` inmutable |
| RNF-06 Recuperación | `init.sql` relanzable y transaccional + `seed.sql` (RTO < 10 min) |

---

## Anexo: Diagrama de Clases UML de Persistencia

Equivalente al diseño relacional, con los tipos de Prisma/TypeScript del backend. La herencia de `Usuario` se representa con generalización. Las relaciones de **composición** (rombo relleno) indican que la parte no existe sin el todo y corresponden a `ON DELETE CASCADE`.

![Diagrama de clases UML de persistencia](img/uml_clases.png)

<details>
<summary>Código Mermaid del diagrama de clases (DOCS/diagrams/uml_clases.mmd)</summary>

```mermaid
classDiagram
    direction TB
    class Usuario {
        +Int id
        +String email
        +String passwordHash
        +String nombre
        +String apellidos
        +RolUsuario rol
        +Boolean activo
        +DateTime? ultimoAcceso
    }
    class Administrador {
        +Boolean esSuperadmin
    }
    class Conserje {
        +TurnoConserje turno
        +String puntoAcceso
    }
    class MiembroDireccion {
        +CargoDireccion cargo
    }
    Usuario <|-- Administrador
    Usuario <|-- Conserje
    Usuario <|-- MiembroDireccion

    class CursoAcademico {
        +Int id
        +String nombre
        +Date fechaInicio
        +Date fechaFin
        +Boolean vigente
    }
    class Grupo {
        +Int id
        +String nombre
        +String ensenanza
        +Int nivel
    }
    class Alumno {
        +Int id
        +String nia
        +String? dniNie
        +String nombre
        +String apellidos
        +Date? fechaNacimiento
        +String? fotoPath
        +String qrToken
        +Boolean activo
        +getEdad() Int
        +esMayorEdad() Boolean
    }
    class Matricula {
        +Int id
        +EstadoMatricula estado
        +Date fechaAlta
        +Date? fechaBaja
    }
    class Observacion {
        +Int id
        +TipoObservacion tipo
        +String texto
        +Boolean sensible
        +Date fechaInicio
        +Date? fechaFin
        +estaVigente() Boolean
    }
    class AutorizacionSalida {
        +Int id
        +TipoAutorizacion tipo
        +String tutorLegal
        +String motivo
        +Date fechaInicio
        +Date? fechaFin
        +DateTime? revocadaEn
    }
    class Movimiento {
        +BigInt id
        +TipoMovimiento tipo
        +EstadoAutorizacionMov estadoAutorizacion
        +String? motivoExcepcion
        +DateTime fechaHora
        +DateTime registradoEn
        +OrigenMovimiento origen
        +String clientUuid
    }
    class Importacion {
        +Int id
        +String nombreFichero
        +FormatoImportacion formato
        +EstadoImportacion estado
        +Int totalFilas
        +Int insertados
        +Int actualizados
    }
    class IncidenciaImportacion {
        +Int id
        +Int numeroLinea
        +TipoIncidencia tipo
        +String mensaje
    }
    class RegistroAuditoria {
        +BigInt id
        +AccionAuditoria accion
        +String? entidad
        +String? detalle
        +DateTime createdAt
    }
    class EmisionCarnet {
        +Int id
        +FormatoCarnet formato
        +DateTime emitidoEn
    }

    CursoAcademico "1" --> "0..*" Grupo : grupos
    Alumno "1" *-- "0..*" Matricula : matriculas
    Grupo "1" --> "0..*" Matricula : matriculas
    Alumno "1" *-- "0..*" Observacion : observaciones
    Usuario "1" --> "0..*" Observacion : redacta
    Alumno "1" *-- "0..*" AutorizacionSalida : autorizaciones
    Usuario "1" --> "0..*" AutorizacionSalida : registra
    Alumno "1" --> "0..*" Movimiento : movimientos
    Conserje "1" --> "0..*" Movimiento : valida
    AutorizacionSalida "0..1" <-- "0..*" Movimiento : autorizacion
    Administrador "1" --> "0..*" Importacion : lanza
    CursoAcademico "1" --> "0..*" Importacion : importaciones
    Importacion "1" *-- "0..*" IncidenciaImportacion : incidencias
    Usuario "0..1" --> "0..*" RegistroAuditoria : auditoria
    Alumno "1" *-- "0..*" EmisionCarnet : carnets
    Administrador "1" --> "0..*" EmisionCarnet : emite
```
</details>
