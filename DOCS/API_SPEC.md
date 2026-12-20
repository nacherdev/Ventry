# Especificación de la API: VENTRY

**Proyecto:** VENTRY, control de acceso y salida del alumnado\
**Equipo:** Horsitos SL (2º DAW): Nacher, Julián, José Javier y David\
**Entrega:** Sesión 10, Diseño de API y Especificación OpenAPI\
**Fecha:** 20/12/2026\
**Estándar:** OpenAPI 3.0.3 · **Metodología:** Design-First\
**Repositorio:** https://github.com/nacherdev/Ventry

| Artefacto | Ruta | Contenido |
|---|---|---|
| Contrato OpenAPI | [`API/openapi.yaml`](../API/openapi.yaml) | 28 rutas, 47 operaciones, 71 schemas, `securitySchemes` JWT |
| Configuración del linter | [`API/redocly.yaml`](../API/redocly.yaml) | Reglas `recommended` de Redocly para validar el contrato |
| Swagger UI | [`docker-compose.yml`](../docker-compose.yml), servicio `swagger-ui` | Documentación navegable en `http://localhost:8081` |
| Capturas | [`DOCS/img/api/`](img/api/) | Evidencias de validación y de Swagger UI (§5) |

---

## 0. Alcance y trazabilidad con el MVP

El contrato cubre el **100 % de los requisitos funcionales del MVP** de la ERS y es coherente con el modelo de datos de la Sesión 9 (`DB/init.sql`): cada recurso corresponde a una tabla o vista, los enumerados del contrato son copia de los `CREATE TYPE` y las restricciones `CHECK`/`UNIQUE` de la base de datos se convierten en errores `400`/`409` documentados.

| Requisito | Prioridad | Endpoints que lo cubren | Tablas / vistas (Sesión 9) |
|---|---|---|---|
| RF-01 Login JWT | Must | `POST /auth/login`, `GET /auth/me` | `usuarios`, `registros_auditoria` |
| RF-02 Usuarios y RBAC | Must | `/usuarios`, `/usuarios/{id}` (CRUD con baja lógica) | `usuarios` + subclases `administradores`, `conserjes`, `miembros_direccion` |
| RF-03 Importación Séneca | Must | `POST /importaciones`, `GET /importaciones[/{id}]` | `importaciones`, `alumnos`, `matriculas`, `grupos` |
| RF-04 Cuarentena | Should | `GET /importaciones/{id}/incidencias` | `incidencias_importacion` |
| RF-05 Búsqueda rápida | Must | `GET /alumnos?q=` (máx. 20 por página) | `alumnos` + índice GIN `pg_trgm` |
| RF-06 Luz Verde / Roja | Must | `GET /alumnos/{alumnoId}/ficha-acceso`, `GET /alumnos/{alumnoId}/foto` | `v_alumnos_acceso`, `v_observaciones_vigentes` |
| RF-07 Lectura QR | Must | `GET /codigos-qr/{qrToken}` | `alumnos.qr_token` (único) |
| RF-08 Carnets QR | Could | `POST /carnets`, `GET /carnets` | `emisiones_carnet` |
| RF-09 Entradas y salidas | Must | `POST /movimientos`, `GET /movimientos[/{id}]`, `GET /alumnos/{alumnoId}/movimientos`, `/alumnos/{alumnoId}/autorizaciones`, `/autorizaciones/{id}` | `movimientos` (inmutable), `autorizaciones_salida` |
| RF-10 Observaciones | Should | `/alumnos/{alumnoId}/observaciones`, `/observaciones/{id}` | `observaciones` |
| RF-11 Modo sin conexión | Should | `POST /movimientos/lotes` + `clientUuid` idempotente | `movimientos.client_uuid`, `origen` |
| RNF-03 Auditoría | — | `GET /registros-auditoria` | `registros_auditoria` (inmutable) |
| Soporte | — | `/cursos-academicos`, `/grupos`, `GET /alumnos/{alumnoId}/matriculas`, `GET /health` | `cursos_academicos`, `grupos`, `matriculas`, `system_status` |

**Tablas que no se exponen como recurso propio:** las subclases de usuario (se gestionan dentro de `/usuarios` con el objeto `perfil`, creadas en la misma transacción que la superclase) y `system_status` (solo la lee `/health`).

---

## 1. Estilo arquitectónico y convenciones

### 1.1 ¿Por qué REST y no GraphQL?

| Criterio | REST (elegido) | GraphQL |
|---|---|---|
| Forma de las consultas | Pocas pantallas y muy fijas (buscador, ficha, registro de salida). Un endpoint por caso de uso basta. | Brilla cuando muchos clientes piden formas de datos distintas. No es nuestro caso. |
| Privacidad (RGPD) | Cada endpoint devuelve un DTO cerrado. Es fácil garantizar que `fechaNacimiento` o la foto de un menor no salen nunca. | El cliente elige los campos: habría que proteger campo a campo en los *resolvers*. |
| Rendimiento (RNF-01) | Caché HTTP por URL y consultas SQL predecibles (índices de la Sesión 9). | Riesgo de consultas N+1 y de caché más compleja. |
| Encaje con la arquitectura (Sesión 8) | Express con *routers*, middlewares `authJwt` y `requireRole` por ruta, Nginx reenvía `/api/*`. | Exigiría Apollo y otro modelo de autorización. |
| Herramientas del módulo | OpenAPI + Swagger UI + mocks (Prism) para que el frontend trabaje antes que el backend. | Esquema SDL, sin Swagger. |

Seguimos el enfoque **pragmático** de Vinay Sahni: REST cuando encaja y soluciones prácticas (sobre `{ data, meta }`, sub-recursos con nombre) cuando REST puro complicaría el cliente.

### 1.2 Reglas de nombrado

- **Sustantivos en plural** y en español, igual que las tablas: `/alumnos`, `/movimientos`, `/autorizaciones`, `/importaciones`. Palabras compuestas en *kebab-case*: `/cursos-academicos`, `/registros-auditoria`, `/codigos-qr`.
- **El verbo HTTP es la acción, nunca la URL.** La PoC de la Sesión 8 tenía `GET /alumnos/buscar`; se sustituye por `GET /alumnos?q=…`. Lo que en la ERS aparecía como `/alumnos/qr/{codigo}` pasa a ser el recurso `/codigos-qr/{qrToken}`, que además evita la ambigüedad con `/alumnos/{alumnoId}/…`.
- **Jerarquía de, como mucho, 2 niveles** para expresar pertenencia: `/alumnos/{alumnoId}/observaciones`. Una vez creado, el recurso hijo tiene su propia URL corta (`/observaciones/{id}`), como recomienda Sahni.
- **Acciones que no son CRUD → sub-recursos con nombre**: la sincronización offline es crear un **lote** (`POST /movimientos/lotes`), la ficha Luz Verde/Roja es una **representación** del alumno (`/alumnos/{alumnoId}/ficha-acceso`) y emitir carnets es crear un **carnet** (`POST /carnets`). La única excepción aceptada es `POST /auth/login`, la convención universal para la autenticación (y la que usan los apuntes).
- **JSON en `camelCase`** (la BD usa `snake_case`; el *mapper* de Prisma traduce). Fechas en ISO-8601: `date` (`2026-12-20`) y `date-time` en UTC (`2026-12-20T11:20:00Z`).

### 1.3 Semántica de los métodos y códigos de éxito

| Método | Uso en VENTRY | Éxito |
|---|---|---|
| `GET` | Leer o listar. Nunca cambia datos (por eso la emisión de carnets es `POST`). | `200` |
| `POST` | Crear un recurso (`usuarios`, `movimientos`, `importaciones`, `lotes`, `carnets`…). | `201` + cabecera `Location` |
| `PATCH` | Modificación parcial: solo los campos que cambian (`minProperties: 1`). No se usa `PUT` para entidades porque el cliente nunca envía el objeto completo. | `200` con el recurso actualizado |
| `PUT` | Reemplazar un recurso completo: solo `PUT /alumnos/{alumnoId}/foto` (la foto se sustituye entera; es idempotente). | `204` |
| `DELETE` | Borrado físico (grupos sin matrículas, observaciones) o **baja lógica** (usuarios → `activo = false`, autorizaciones → `revocada_en`), porque `movimientos` y `registros_auditoria` las referencian con `ON DELETE RESTRICT`. | `204` |

**Recursos inmutables:** `movimientos` y `registros_auditoria` no tienen `PUT`, `PATCH` ni `DELETE` (Express responde `405`). Es la traducción en la API del trigger `trg_movimientos_inmutable` (RF-09 regla 2).

**Idempotencia de `POST /movimientos`:** la SPA genera un `clientUuid` (`crypto.randomUUID()`) por movimiento. Si llega dos veces (reintento tras un corte de red), la API devuelve `200` con el movimiento original en lugar de duplicarlo, gracias al `UNIQUE (client_uuid)` de la tabla.

### 1.4 Versionado

La versión va en la ruta: **`/api/v1`**. Nginx reenvía `/api/*` al contenedor `backend:3000` sin tocar la ruta (arquitectura de la Sesión 8). Un cambio incompatible (renombrar un campo, cambiar un código de error) obligará a publicar `/api/v2` y mantener `v1` mientras haya tablets de conserjería con la versión anterior en caché. Los cambios compatibles (campos nuevos opcionales, endpoints nuevos) se añaden a `v1` subiendo `info.version` (SemVer).

### 1.5 Paginación, filtrado y ordenación

Todas las colecciones se paginan, filtran y ordenan con **query params**:

| Parámetro | Ejemplo | Regla |
|---|---|---|
| `page` | `page=2` | Empieza en 1. Por defecto 1. |
| `limit` | `limit=20` | Por defecto 20, máximo 100. En `GET /alumnos` el máximo es **20** (RF-05 regla 3). |
| `q` | `q=martin` | Búsqueda de texto; mínimo 2 caracteres (`400 QUERY_TOO_SHORT`). Sin distinguir mayúsculas ni tildes. |
| Filtros | `tipo=SALIDA&estadoAutorizacion=EXCEPCIONAL` | Un parámetro por campo filtrable, con los mismos nombres y enumerados que el DTO. |
| Rango de fechas | `desde=2026-12-01T00:00:00Z&hasta=2026-12-21T00:00:00Z` | `desde` incluido, `hasta` excluido. |
| `sort` | `sort=-fechaHora` · `sort=apellidos,nombre` | `-` delante = descendente. Varios campos separados por coma. |

**Formato de la respuesta paginada.** El cuerpo lleva un sobre con los datos y los metadatos (lo que ya devolvía la PoC), y además las cabeceras que recomienda Sahni, para clientes que prefieran no leer el cuerpo:

```http
GET /api/v1/alumnos?q=mar&page=1&limit=20
Authorization: Bearer eyJhbGciOi...

HTTP/1.1 200 OK
Content-Type: application/json
X-Total-Count: 137
Link: </api/v1/alumnos?q=mar&page=2&limit=20>; rel="next", </api/v1/alumnos?q=mar&page=7&limit=20>; rel="last"

{
  "data": [
    { "id": 41, "nombreCompleto": "Lucía Martín Romero", "curso": "2º DAW A",
      "esMayorEdad": true, "estadoLuz": "VERDE" }
  ],
  "meta": { "page": 1, "limit": 20, "totalItems": 137, "totalPages": 7 }
}
```

### 1.6 DTOs de entrada y de salida

Cada recurso tiene DTOs separados, definidos una sola vez en `components/schemas` y reutilizados con `$ref`:

| Tipo | Convención | Ejemplos |
|---|---|---|
| Entrada de creación | `Create…DTO` (campos obligatorios en `required`) | `CreateUsuarioDTO`, `CreateMovimientoDTO`, `CreateAutorizacionSalidaDTO` |
| Entrada de modificación | `Update…DTO` (todo opcional, `minProperties: 1`) | `UpdateUsuarioDTO`, `UpdateAlumnoDTO`, `UpdateObservacionDTO` |
| Salida | `…ResponseDTO` y listas `…PageDTO` | `UsuarioResponseDTO`, `MovimientoResponseDTO`, `MovimientoPageDTO` |
| Referencias embebidas | `…ResumenDTO` | `UsuarioResumenDTO` (autor, conserje), `AlumnoResumenDTO` |
| Vistas específicas | Nombre de la ERS | `FichaAccesoAlumnoDTO` (RF-06), `AlumnoBusquedaDTO` (RF-05) |

**Campos que nunca salen de la API** (minimización de datos, RNF-03 y patrón P-03 de la Sesión 8):

| Campo en BD | Dónde se recibe | Qué se devuelve en su lugar |
|---|---|---|
| `usuarios.password_hash` | `password` en `CreateUsuarioDTO` (`writeOnly`) | Nada |
| `alumnos.fecha_nacimiento` | `fechaNacimiento` en `CreateAlumnoDTO` (`writeOnly`) | `esMayorEdad`, `estadoLuz` y, solo con Luz Verde, `edad`; `tieneFechaNacimiento` para el administrador |
| `alumnos.dni_nie` | `dniNie` (`writeOnly`) | `dniNieEnmascarado` (`*****678Z`) |
| `alumnos.qr_token` | — | Solo viaja dentro del carnet. Se busca con `/codigos-qr/{qrToken}` pero nunca aparece en un JSON |
| `alumnos.foto_path` | `PUT /alumnos/{alumnoId}/foto` | `fotoUrl` (solo mayores); la foto de un menor responde `403` |
| `incidencias_importacion.linea_original` | — | `mensaje` y `nia`; la línea cruda puede contener datos sensibles |

La ficha de acceso (`FichaAccesoAlumnoDTO`) aplica la regla RF-06 en el servidor: con `estadoLuz = ROJO` los campos `edad` y `fotoUrl` llegan a `null`, las observaciones sensibles se filtran y se añade el `aviso` de restricción. El frontend no decide qué ocultar: nunca recibe el dato.

### 1.7 Otras decisiones (Sahni)

- **`Content-Type: application/json` obligatorio** en `POST`/`PATCH` con cuerpo JSON. Otro tipo → `415`.
- **Las respuestas de creación y modificación devuelven el recurso completo**, para que el cliente no tenga que hacer otro `GET`.
- **Limitación de peticiones:** `POST /auth/login` admite 5 intentos por minuto e IP; el resto de la API, 300 peticiones por minuto y usuario. Al superarlo: `429` con `Retry-After` y las cabeceras `X-Rate-Limit-Limit`, `X-Rate-Limit-Remaining` y `X-Rate-Limit-Reset`.
- **Caché:** `GET /alumnos/{alumnoId}/foto` se sirve con `Cache-Control: private, max-age=600`. El resto de respuestas con datos personales, con `Cache-Control: no-store`.
- **Compresión gzip** en Nginx para las respuestas JSON.

---

## 2. Seguridad y autenticación

### 2.1 Mecanismo

`securitySchemes.BearerAuth` (HTTP Bearer, formato JWT) se aplica a **toda la API** en el nivel raíz del contrato. Solo dos operaciones lo anulan con `security: []`: `GET /health` y `POST /auth/login`.

| Elemento | Valor | Requisito |
|---|---|---|
| Algoritmo | HS256, secreto en la variable de entorno `JWT_SECRET` (fuera del repositorio) | RNF-02 |
| Caducidad | 60 minutos (`expiresIn: 3600`) | RF-01 regla 3, RNF-02 |
| Contenido (*payload*) | `sub` (id del usuario), `rol`, `iat`, `exp`. Nada de datos personales | RF-01 |
| Contraseñas | BCrypt con coste 12 (`CHECK` en `usuarios.password_hash`) | RNF-02 |
| Transporte | HTTPS (TLS 1.2/1.3) en Nginx en preproducción y producción | RNF-02 |
| Estado en servidor | Ninguno: API *stateless*, escalable detrás de Nginx | Sesión 8 |

### 2.2 Flujo de obtención y envío del token

![Flujo de autenticación JWT](img/api/flujo_jwt.png)

<details>
<summary>Código Mermaid del diagrama (DOCS/diagrams/api_auth_flow.mmd)</summary>

```mermaid
sequenceDiagram
    autonumber
    participant SPA as React SPA (tablet)
    participant NG as Nginx
    participant API as Express API
    participant DB as PostgreSQL
    SPA->>NG: POST /api/v1/auth/login {email, password}
    NG->>API: reenvía /api/*
    API->>DB: SELECT usuario por email (activo = true)
    API->>API: bcrypt.compare(password, password_hash)
    API->>DB: INSERT registros_auditoria (LOGIN_OK / LOGIN_FALLIDO)
    API-->>SPA: 200 {accessToken, tokenType: "Bearer", expiresIn: 3600, userRole}
    Note over SPA: Guarda el token en memoria (sessionStorage como respaldo)
    SPA->>NG: GET /api/v1/alumnos?q=mar<br/>Authorization: Bearer <accessToken>
    NG->>API: reenvía con X-Forwarded-For
    API->>API: authJwt: verifica firma y exp → req.user = {id, rol}
    API->>API: requireRole('ROLE_CONSERJE', ...) 
    API-->>SPA: 200 {data, meta}
    Note over SPA,API: Token caducado o ausente → 401 → la SPA vuelve al login
```
</details>

1. **Login.** `POST /auth/login` con `LoginRequestDTO`. Si el email no existe, la cuenta está desactivada o la contraseña no coincide, la respuesta es siempre la misma: `401 INVALID_CREDENTIALS` (no revela qué campo falló, RF-01 regla 2).
2. **Envío.** Cada petición lleva la cabecera `Authorization: Bearer <accessToken>`. En Swagger UI se introduce una vez con el botón **Authorize** (captura §5.3).
3. **Comprobación.** La cadena de middlewares de Express es `helmet → cors → json → requestLogger → authJwt → requireRole(...roles) → controller → errorHandler`.
4. **Caducidad.** Al expirar el token la API responde `401 TOKEN_EXPIRED`; `services/api.ts` del frontend (punto único de salida HTTP) limpia la sesión y redirige al login. En el MVP no hay *refresh token*: una jornada de conserjería requiere volver a entrar cada hora, lo que se considera aceptable por seguridad en un puesto compartido. Cerrar sesión consiste en descartar el token en el cliente.

### 2.3 Control de acceso por roles (RBAC)

Cada operación declara sus roles en dos sitios: el texto del `summary` y la extensión **`x-roles`**, que Swagger UI muestra en el apartado *Extensions* y que el backend puede leer para generar las reglas de `requireRole`.

| Recurso | ROLE_ADMIN | ROLE_DIRECCION | ROLE_CONSERJE |
|---|---|---|---|
| `/usuarios` | CRUD completo | — | — |
| `/cursos-academicos`, `/grupos` | CRUD | Lectura | Lectura |
| `/alumnos` (búsqueda), `/codigos-qr`, `ficha-acceso`, `foto` | Sí | Sí | Sí |
| `/alumnos` (alta, edición, matrículas) | Escritura y lectura | Lectura | — |
| Observaciones | Crear, editar, borrar | Crear, editar, borrar | Solo vigentes y no sensibles si es menor |
| Autorizaciones de salida | Registrar y revocar | Registrar y revocar | Lectura |
| `POST /movimientos`, `/movimientos/lotes` | — | — | **Solo conserjes** |
| `GET /movimientos` | Todo el histórico | Todo el histórico | Solo el día actual |
| `/importaciones`, `/carnets`, `/registros-auditoria` | Sí | — | — |

**Doble barrera:** además del middleware, la base de datos impide por FK que alguien que no sea conserje registre un movimiento (`movimientos.conserje_id → conserjes`) o que alguien que no sea administrador lance una importación (`importaciones.administrador_id → administradores`).

**Diferencia entre 401 y 403:** `401` = no sé quién eres (falta token, firma inválida o caducado). `403` = sé quién eres, pero tu rol no puede hacer esto (`FORBIDDEN_ROLE`), o el dato está protegido por privacidad (`MINOR_DATA_RESTRICTED`).

---

## 3. Catálogo de endpoints

Base URL: `http://localhost:8080/api/v1` (Docker Compose a través de Nginx). Roles: ADMIN = `ROLE_ADMIN`, CONSERJE = `ROLE_CONSERJE`, DIRECCIÓN = `ROLE_DIRECCION`. Todos los códigos de error usan el esquema `ErrorResponse` (§4). Esta tabla se ha generado a partir de `API/openapi.yaml`, así que coincide con el contrato.

**Sistema**

| # | Método | Ruta | Rol permitido | Descripción | Códigos HTTP |
|---|---|---|---|---|---|
| 1 | `GET` | `/health` | Público | Comprobar el estado de la API y de la base de datos | 200, 429, 503 |

**Autenticación**

| # | Método | Ruta | Rol permitido | Descripción | Códigos HTTP |
|---|---|---|---|---|---|
| 2 | `POST` | `/auth/login` | Público | Iniciar sesión y obtener un JWT | 200, 400, 401, 429, 500 |
| 3 | `GET` | `/auth/me` | ADMIN, CONSERJE, DIRECCIÓN | Obtener el perfil del usuario autenticado | 200, 401, 500 |

**Usuarios**

| # | Método | Ruta | Rol permitido | Descripción | Códigos HTTP |
|---|---|---|---|---|---|
| 4 | `GET` | `/usuarios` | ADMIN | Listar el personal | 200, 400, 401, 403, 500 |
| 5 | `POST` | `/usuarios` | ADMIN | Crear una cuenta de personal | 201, 400, 401, 403, 409, 415, 500 |
| 6 | `GET` | `/usuarios/{id}` | ADMIN | Obtener un usuario | 200, 401, 403, 404, 500 |
| 7 | `PATCH` | `/usuarios/{id}` | ADMIN | Modificar parcialmente un usuario | 200, 400, 401, 403, 404, 409, 415, 500 |
| 8 | `DELETE` | `/usuarios/{id}` | ADMIN | Desactivar un usuario, baja lógica | 204, 401, 403, 404, 409, 500 |

**Cursos académicos**

| # | Método | Ruta | Rol permitido | Descripción | Códigos HTTP |
|---|---|---|---|---|---|
| 9 | `GET` | `/cursos-academicos` | ADMIN, CONSERJE, DIRECCIÓN | Listar cursos académicos | 200, 400, 401, 500 |
| 10 | `POST` | `/cursos-academicos` | ADMIN | Crear un curso académico | 201, 400, 401, 403, 409, 415, 500 |
| 11 | `GET` | `/cursos-academicos/{id}` | ADMIN, CONSERJE, DIRECCIÓN | Obtener un curso académico | 200, 401, 404, 500 |
| 12 | `PATCH` | `/cursos-academicos/{id}` | ADMIN | Modificar un curso académico o marcarlo como vigente | 200, 400, 401, 403, 404, 409, 415, 500 |

**Grupos**

| # | Método | Ruta | Rol permitido | Descripción | Códigos HTTP |
|---|---|---|---|---|---|
| 13 | `GET` | `/grupos` | ADMIN, CONSERJE, DIRECCIÓN | Listar grupos | 200, 400, 401, 500 |
| 14 | `POST` | `/grupos` | ADMIN | Crear un grupo | 201, 400, 401, 403, 404, 409, 415, 500 |
| 15 | `GET` | `/grupos/{id}` | ADMIN, CONSERJE, DIRECCIÓN | Obtener un grupo | 200, 401, 404, 500 |
| 16 | `PATCH` | `/grupos/{id}` | ADMIN | Modificar un grupo | 200, 400, 401, 403, 404, 409, 415, 500 |
| 17 | `DELETE` | `/grupos/{id}` | ADMIN | Eliminar un grupo sin matrículas | 204, 401, 403, 404, 409, 500 |

**Alumnos**

| # | Método | Ruta | Rol permitido | Descripción | Códigos HTTP |
|---|---|---|---|---|---|
| 18 | `GET` | `/alumnos` | ADMIN, CONSERJE, DIRECCIÓN | Buscar alumnos por nombre, apellidos, DNI/NIE o NIA | 200, 400, 401, 403, 500 |
| 19 | `POST` | `/alumnos` | ADMIN | Dar de alta un alumno a mano | 201, 400, 401, 403, 404, 409, 415, 500 |
| 20 | `GET` | `/codigos-qr/{qrToken}` | ADMIN, CONSERJE, DIRECCIÓN | Abrir la ficha de acceso escaneando el QR | 200, 400, 401, 403, 404, 500 |
| 21 | `GET` | `/alumnos/{alumnoId}` | ADMIN, DIRECCIÓN | Obtener la ficha administrativa de un alumno | 200, 401, 403, 404, 500 |
| 22 | `PATCH` | `/alumnos/{alumnoId}` | ADMIN | Corregir datos o dar de baja a un alumno | 200, 400, 401, 403, 404, 409, 415, 500 |
| 23 | `GET` | `/alumnos/{alumnoId}/ficha-acceso` | ADMIN, CONSERJE, DIRECCIÓN | Obtener la ficha de acceso Luz Verde / Luz Roja | 200, 401, 403, 404, 500 |
| 24 | `GET` | `/alumnos/{alumnoId}/foto` | ADMIN, CONSERJE, DIRECCIÓN | Descargar la fotografía de un alumno mayor de edad | 200, 401, 403, 404, 500 |
| 25 | `PUT` | `/alumnos/{alumnoId}/foto` | ADMIN | Subir o reemplazar la fotografía | 204, 400, 401, 403, 404, 413, 415, 500 |
| 26 | `GET` | `/alumnos/{alumnoId}/matriculas` | ADMIN, DIRECCIÓN | Histórico de matrículas del alumno | 200, 401, 403, 404, 500 |

**Observaciones**

| # | Método | Ruta | Rol permitido | Descripción | Códigos HTTP |
|---|---|---|---|---|---|
| 27 | `GET` | `/alumnos/{alumnoId}/observaciones` | ADMIN, CONSERJE, DIRECCIÓN | Listar las observaciones de un alumno | 200, 400, 401, 403, 404, 500 |
| 28 | `POST` | `/alumnos/{alumnoId}/observaciones` | ADMIN, DIRECCIÓN | Añadir una observación a la ficha | 201, 400, 401, 403, 404, 415, 500 |
| 29 | `GET` | `/observaciones/{id}` | ADMIN, DIRECCIÓN | Obtener una observación | 200, 401, 403, 404, 500 |
| 30 | `PATCH` | `/observaciones/{id}` | ADMIN, DIRECCIÓN | Modificar una observación | 200, 400, 401, 403, 404, 415, 500 |
| 31 | `DELETE` | `/observaciones/{id}` | ADMIN, DIRECCIÓN | Eliminar una observación | 204, 401, 403, 404, 500 |

**Autorizaciones de salida**

| # | Método | Ruta | Rol permitido | Descripción | Códigos HTTP |
|---|---|---|---|---|---|
| 32 | `GET` | `/alumnos/{alumnoId}/autorizaciones` | ADMIN, CONSERJE, DIRECCIÓN | Listar las autorizaciones de salida de un alumno | 200, 400, 401, 404, 500 |
| 33 | `POST` | `/alumnos/{alumnoId}/autorizaciones` | ADMIN, DIRECCIÓN | Registrar una autorización del tutor legal | 201, 400, 401, 403, 404, 409, 415, 500 |
| 34 | `GET` | `/autorizaciones/{id}` | ADMIN, CONSERJE, DIRECCIÓN | Obtener una autorización | 200, 401, 404, 500 |
| 35 | `DELETE` | `/autorizaciones/{id}` | ADMIN, DIRECCIÓN | Revocar una autorización, baja lógica | 204, 401, 403, 404, 409, 500 |

**Movimientos**

| # | Método | Ruta | Rol permitido | Descripción | Códigos HTTP |
|---|---|---|---|---|---|
| 36 | `GET` | `/movimientos` | ADMIN, CONSERJE, DIRECCIÓN | Consultar el histórico de entradas y salidas | 200, 400, 401, 403, 500 |
| 37 | `POST` | `/movimientos` | CONSERJE | Registrar una entrada o salida | 200, 201, 400, 401, 403, 404, 409, 415, 500 |
| 38 | `POST` | `/movimientos/lotes` | CONSERJE | Sincronizar la cola del modo sin conexión | 200, 400, 401, 403, 413, 415, 500 |
| 39 | `GET` | `/movimientos/{id}` | ADMIN, CONSERJE, DIRECCIÓN | Obtener un movimiento | 200, 401, 403, 404, 500 |
| 40 | `GET` | `/alumnos/{alumnoId}/movimientos` | ADMIN, CONSERJE, DIRECCIÓN | Histórico de movimientos de un alumno | 200, 400, 401, 403, 404, 500 |

**Importaciones**

| # | Método | Ruta | Rol permitido | Descripción | Códigos HTTP |
|---|---|---|---|---|---|
| 41 | `GET` | `/importaciones` | ADMIN | Historial de importaciones de Séneca | 200, 400, 401, 403, 500 |
| 42 | `POST` | `/importaciones` | ADMIN | Subir un fichero de Séneca y procesarlo | 201, 400, 401, 403, 404, 409, 413, 415, 500 |
| 43 | `GET` | `/importaciones/{id}` | ADMIN | Obtener el resumen de una importación | 200, 401, 403, 404, 500 |
| 44 | `GET` | `/importaciones/{id}/incidencias` | ADMIN | Listar las filas en cuarentena de una importación | 200, 400, 401, 403, 404, 500 |

**Carnets**

| # | Método | Ruta | Rol permitido | Descripción | Códigos HTTP |
|---|---|---|---|---|---|
| 45 | `GET` | `/carnets` | ADMIN | Historial de carnets emitidos | 200, 400, 401, 403, 500 |
| 46 | `POST` | `/carnets` | ADMIN | Emitir y descargar carnets con QR | 201, 400, 401, 403, 404, 409, 415, 500 |

**Auditoría**

| # | Método | Ruta | Rol permitido | Descripción | Códigos HTTP |
|---|---|---|---|---|---|
| 47 | `GET` | `/registros-auditoria` | ADMIN | Consultar el registro de auditoría | 200, 400, 401, 403, 500 |

**Resumen:** 47 operaciones en 28 rutas: 26 `GET`, 11 `POST`, 5 `PATCH`, 1 `PUT` y 4 `DELETE`. Hay 2 rutas públicas y 45 protegidas con JWT.

### 3.1 Reglas de negocio destacadas

**Base legal de una salida (`POST /movimientos`, RF-09).** El cliente nunca envía `estadoAutorizacion`: lo calcula el servidor.

| Caso | `estadoAutorizacion` guardado | Respuesta |
|---|---|---|
| `ENTRADA` | `NO_REQUERIDA` | `201` |
| `SALIDA` de un mayor de edad | `MAYOR_EDAD` | `201` |
| `SALIDA` de un menor con autorización vigente (fecha y franja horaria) | `AUTORIZACION_PREVIA` + `autorizacionId` | `201` |
| `SALIDA` de un menor con `autorizacionExcepcional: true` y `motivoExcepcion` (≥ 10 caracteres) | `EXCEPCIONAL` (+ auditoría `SALIDA_EXCEPCIONAL`) | `201` |
| `SALIDA` de un menor con `denegada: true` | `DENEGADA` (queda constancia del intento) | `201` |
| `SALIDA` de un menor sin nada de lo anterior | — (no se guarda) | `409 EXIT_BLOCKED_MINOR` |
| Mismo `clientUuid` ya recibido | — | `200` con el movimiento original |

Estas reglas son las mismas que los `CHECK` `ck_movimientos_tipo_estado`, `ck_movimientos_autorizacion` y `ck_movimientos_excepcion` de la tabla `movimientos`.

**Sincronización offline (`POST /movimientos/lotes`, RF-11).** Cada elemento del lote se procesa por separado y se responde `200` con el resultado de cada uno (`CREADO`, `DUPLICADO` o `RECHAZADO` con su `ErrorResponse`). Así, un movimiento bloqueado no impide guardar el resto. Se conserva la `fechaHora` original y se marca `origen = OFFLINE_SYNC`.

**Importación de Séneca (`POST /importaciones`, RF-03/RF-04).** `multipart/form-data` con `fichero` y `cursoAcademicoId`. Cabeceras o tipos inválidos → `400 INVALID_IMPORT_FILE` con la lista de líneas en `details` (no se importa nada). Las filas sin fecha de nacimiento o sin identificador no detienen la carga: van a `incidencias_importacion` y se consultan en `GET /importaciones/{id}/incidencias`. Se devuelve `201` con el resumen `{ totalProcesados, insertados, actualizados, errores }` de la ERS. (La ERS indicaba `200`; se usa `201` porque se crea un recurso `importacion`.)

---

## 4. Gestión estandarizada de errores

### 4.1 Estructura JSON única

Todas las respuestas `4xx` y `5xx` usan el schema `ErrorResponse` (inspirado en RFC 9457 y en el formato de los apuntes). Las respuestas repetidas (`400`, `401`, `403`, `404`, `409`, `413`, `415`, `429`, `500`) se definen una vez en `components/responses` y se referencian con `$ref` desde cada operación.

```json
{
  "timestamp": "2026-12-20T11:20:31Z",
  "status": 409,
  "error": "Conflict",
  "code": "EXIT_BLOCKED_MINOR",
  "message": "Salida bloqueada. El alumno es menor y no tiene autorización vigente.",
  "path": "/api/v1/movimientos",
  "details": [
    { "field": "autorizacionExcepcional",
      "issue": "Confirma la salida excepcional e indica un motivo (mín. 10 caracteres)" }
  ]
}
```

| Campo | Obligatorio | Uso |
|---|---|---|
| `timestamp` | Sí | Momento del error en UTC; sirve para cruzarlo con los logs del contenedor |
| `status` | Sí | Código HTTP, repetido en el cuerpo |
| `error` | Sí | Frase estándar del código (`Bad Request`, `Conflict`…) |
| `code` | Sí | **Código de negocio estable**: el frontend decide con él qué mostrar (alerta sonora, pedir motivo…). No cambia aunque cambie el texto |
| `message` | Sí | Texto en español apto para mostrar al usuario |
| `path` | Sí | Ruta que falló |
| `details` | No | Lista de `{ field, issue, line? }`: errores por campo (validación) o por línea (importación) |

**Lo que nunca aparece en un error:** trazas de pila, sentencias SQL, nombres de restricciones o datos de otros usuarios. El `errorHandler` de Express registra el error completo en el log y devuelve `500 INTERNAL_ERROR` con un mensaje genérico.

### 4.2 Catálogo de códigos de negocio

| HTTP | `code` | Cuándo se produce | Dónde |
|---|---|---|---|
| 400 | `VALIDATION_ERROR` | JSON mal formado, campo obligatorio ausente, formato o longitud incorrectos, `CHECK` de la BD (fechas incoherentes, franja horaria incompleta…) | Cualquier operación con cuerpo o parámetros |
| 400 | `QUERY_TOO_SHORT` | `q` con menos de 2 caracteres (RF-05 regla 2) | `GET /alumnos`, `GET /usuarios`, `GET /grupos` |
| 400 | `INVALID_IMPORT_FILE` | Cabeceras o tipos del fichero de Séneca inválidos (RF-03 regla 1) | `POST /importaciones` |
| 401 | `INVALID_CREDENTIALS` | Email o contraseña incorrectos, o cuenta desactivada | `POST /auth/login` |
| 401 | `TOKEN_MISSING` | Falta la cabecera `Authorization` | Todas las rutas protegidas |
| 401 | `TOKEN_INVALID` | Firma del JWT incorrecta o token mal formado | Todas las rutas protegidas |
| 401 | `TOKEN_EXPIRED` | Han pasado más de 60 minutos | Todas las rutas protegidas |
| 403 | `FORBIDDEN_ROLE` | El rol del token no está en `x-roles` | Todas las rutas protegidas |
| 403 | `MINOR_DATA_RESTRICTED` | Se pide la foto de un menor (RF-06, RNF-03) | `GET /alumnos/{alumnoId}/foto` |
| 404 | `RESOURCE_NOT_FOUND` | El id no existe (o el recurso referenciado en el cuerpo) | Rutas con `{id}`/`{alumnoId}` y FK del cuerpo |
| 404 | `QR_NOT_FOUND` | QR inexistente, alumno de baja o sin matrícula vigente (RF-07 regla 2) | `GET /codigos-qr/{qrToken}` |
| 409 | `EMAIL_ALREADY_EXISTS` | Email repetido (`uq_usuarios_email`, RF-02 regla 2) | `POST`/`PATCH /usuarios` |
| 409 | `NIA_ALREADY_EXISTS` / `DNI_ALREADY_EXISTS` | NIA o DNI/NIE repetido | `POST`/`PATCH /alumnos` |
| 409 | `DUPLICATE_RESOURCE` | Otro `UNIQUE` (nombre de curso, grupo repetido en un curso) | Cursos y grupos |
| 409 | `SELF_DEACTIVATION_FORBIDDEN` | Un administrador intenta desactivarse (RF-02 regla 3) | `PATCH`/`DELETE /usuarios/{id}` |
| 409 | `RESOURCE_IN_USE` | Borrar algo referenciado con `RESTRICT` (grupo con matrículas) | `DELETE /grupos/{id}` |
| 409 | `EXIT_BLOCKED_MINOR` | Salida de un menor sin autorización ni confirmación excepcional (RF-09 regla 1) | `POST /movimientos`, lotes |
| 409 | `AUTHORIZATION_NOT_REQUIRED` | Autorización para un alumno mayor de edad | `POST /alumnos/{alumnoId}/autorizaciones` |
| 409 | `AUTHORIZATION_ALREADY_REVOKED` | Revocar dos veces | `DELETE /autorizaciones/{id}` |
| 409 | `IMPORT_IN_PROGRESS` | Ya hay una importación `EN_PROCESO` | `POST /importaciones` |
| 409 | `CARNET_NOT_AVAILABLE` | Carnet para un alumno menor o de baja (RF-08 regla 2) | `POST /carnets` |
| 413 | `PAYLOAD_TOO_LARGE` | Fichero de más de 5 MB, foto de más de 2 MB o lote de más de 200 | Importaciones, fotos, lotes |
| 415 | `UNSUPPORTED_MEDIA_TYPE` | `Content-Type` distinto del esperado | Operaciones con cuerpo |
| 429 | `RATE_LIMIT_EXCEEDED` | Más de 5 logins por minuto e IP, o más de 300 peticiones por minuto | Login y resto de la API |
| 500 | `INTERNAL_ERROR` | Excepción no controlada | Cualquiera |
| 503 | `DATABASE_UNAVAILABLE` | PostgreSQL no responde | `GET /health` |

**Por qué `409` y no `422` para las reglas de negocio.** Los apuntes reservan `422` para JSON válido que incumple reglas semánticas. Las reglas de VENTRY que fallan no dependen del cuerpo en sí, sino del **estado actual del sistema** (el alumno es menor, la autorización ya está revocada, el email ya existe), así que se tratan como conflicto con el estado del recurso (`409`). Los errores que dependen solo del cuerpo son `400 VALIDATION_ERROR`. Con dos códigos claros, el frontend sabe si debe corregir el formulario (`400`) o mostrar un aviso de negocio (`409`).

**Correspondencia con la base de datos.** El `errorHandler` traduce los errores de Prisma: `P2002` (violación de `UNIQUE`) → `409`; `P2003` (FK) → `404` si falta el padre o `409 RESOURCE_IN_USE` si hay hijos con `RESTRICT`; violación de `CHECK` → `400 VALIDATION_ERROR`. La validación de entrada se hace antes con el mismo esquema del contrato, para no llegar a la BD con datos inválidos.

---

## 5. Validación en Swagger UI

### 5.1 Cómo abrir el contrato

- **Archivo:** [`API/openapi.yaml`](../API/openapi.yaml) (OpenAPI 3.0.3).
- **Swagger UI en local (servicio opcional del `docker-compose.yml`):**

  ```bash
  docker compose up -d swagger-ui
  # Abrir http://localhost:8081
  ```

  El servicio monta `./API` en modo solo lectura, de modo que cualquier cambio en el YAML se ve al recargar la página.
- **Swagger Editor:** pegar el contenido de `API/openapi.yaml` en https://editor.swagger.io o abrirlo con la extensión de VS Code *OpenAPI (Swagger) Editor*.
- **Linter en línea de comandos (también sirve para CI):**

  ```bash
  npx @redocly/cli lint API/openapi.yaml --config API/redocly.yaml
  ```

### 5.2 Contrato sin errores

El contrato se ha validado con tres herramientas distintas: **Redocly CLI** (reglas `recommended`), **Spectral** (reglas `spectral:oas`) y **Swagger Parser** (el motor de Swagger UI y Swagger Editor). Resultado: **0 errores y 0 avisos** y ninguna referencia `$ref` rota. Además, todos los ejemplos (`example`/`examples`) cumplen su schema.

![Validación del contrato](img/api/00_validacion.png)

### 5.3 Capturas de Swagger UI

**Portada:** información de la API, convenciones, servidores y botón *Authorize*.

![Portada de Swagger UI](img/api/01_portada.png)

**Catálogo de operaciones agrupadas por recurso** (el candado indica que la operación necesita JWT):

![Catálogo de endpoints, parte 1](img/api/02_catalogo_1.png)

![Catálogo de endpoints, parte 2](img/api/02_catalogo_2.png)

**Autorización Bearer JWT:** el token se introduce una vez y Swagger UI lo envía en la cabecera `Authorization` de todas las peticiones.

![Diálogo Authorize con BearerAuth](img/api/03_authorize.png)

**`POST /auth/login`** (operación pública): cuerpo `LoginRequestDTO`, respuesta `LoginResponseDTO` y errores `400`, `401` y `429`.

![POST /auth/login](img/api/04_login.png)

**`POST /movimientos`**: tabla de la base legal de cada salida, ejemplos de petición seleccionables, respuestas `201`/`200` y la extensión `x-roles`.

![POST /movimientos](img/api/05_movimientos.png)

**`GET /codigos-qr/{qrToken}`**: ejemplo de ficha de un **menor (Luz Roja)**, sin edad, sin foto, sin observaciones sensibles y con el aviso de restricción.

![GET /codigos-qr/{qrToken}](img/api/06_qr_ficha.png)

**`GET /alumnos`** (RF-05): parámetros de búsqueda, paginación (máximo 20), filtros y ordenación, cabeceras `X-Total-Count` y `Link`.

![GET /alumnos](img/api/07_busqueda.png)

**Schemas:** formato único de error `ErrorResponse`, DTO de entrada `CreateMovimientoDTO` y DTO de salida `UsuarioResponseDTO` (sin contraseña, con el perfil de la subclase).

![ErrorResponse](img/api/08_error_schema.png)

![CreateMovimientoDTO](img/api/09_dto_entrada.png)

![UsuarioResponseDTO](img/api/10_dto_salida.png)

---

## 6. Próximos pasos (Sprint 2)

1. **Servidor *mock*** con Prism (`npx @stoplight/prism-cli mock API/openapi.yaml`) para que el frontend desarrolle el buscador, la ficha y el registro de salidas sin esperar al backend.
2. **Validación automática en Express** con `express-openapi-validator` a partir del mismo YAML: el contrato pasa a ser la única fuente de verdad de las reglas de entrada.
3. **Migrar el backend de la PoC** al esquema de la Sesión 9 y a las rutas de este contrato (`/alumnos/buscar` → `/alumnos?q=`).
4. **Lint del contrato en CI** (GitHub Actions) con Redocly en cada *pull request* que toque `API/`.
