# Documentación Técnica y Auditoría de IA — Sistema de Gestión de Biblioteca

Documento técnico consolidado del proyecto final de Bases de Datos
(PostgreSQL 16 + Node.js + pgAdmin + Docker). Integra el modelo relacional
actual, el proceso ETL con tablas de paso (*staging*), la arquitectura de
seguridad basada en roles (RBAC) en PostgreSQL, la API REST en Node.js, el
respaldo lógico y la bitácora de auditoría del uso de Inteligencia Artificial.

**Estado documental:** los apartados técnicos descritos a continuación se
basan en los archivos del repositorio y en validaciones ejecutadas sobre el
entorno Docker activo. Este documento distingue explícitamente entre el
código implementado y las verificaciones que aún están pendientes. No sustituye
la lista operativa [`pendientes.md`](./pendientes.md).

**Validación documentada al 14 de diciembre de 2026:** PostgreSQL 16 y la API
REST en Node.js (`curso_node`) están activos y saludables. Existen 27 cuentas
con hash bcrypt, los cinco roles de aplicación (`LOGIN`, `NOINHERIT`,
`NOSUPERUSER`), el propietario interno `biblioteca_fn_owner`, el índice único
parcial `prestamo_una_unidad_abierta` y los triggers/funciones de negocio. Se
resolvió el arranque de `dotenv`, se verificaron los cinco pools sin
superusuario, `pruebas-permisos.sql` terminó sin errores, `GET /openapi.json` y
`GET /docs` respondieron `200`, y la colección `pruebas-vscode.http` (REST
Client) se ejecutó completa validando logins, reglas `BP001`–`BP005`, reportes,
cuentas y edición/baja lógica de libros.

**Convenciones usadas en este documento:**

- PostgreSQL se identifica como motor principal de integridad y autorizaciones.
- Las rutas de API se muestran en formato REST.
- `200`, `201`, `400`, `401`, `403`, `404`, `409` y `422` son estados HTTP.
- Las credenciales locales son exclusivamente de desarrollo.
- El Hito 6 no se considera en esta evaluación.

---

## Tabla de Contenido

- [Parte I. Esquema Relacional y Carga de Datos (ETL / Staging)](#parte-i-esquema-relacional-y-carga-de-datos-etl--staging)
- [Parte II. Roles y Seguridad en PostgreSQL (`roles.sql` y `SECURITY DEFINER`)](#parte-ii-roles-y-seguridad-en-postgresql-rolessql-y-security-definer)
- [Parte III. Arquitectura y Módulos de la API REST (`node/proyecto/`)](#parte-iii-arquitectura-y-módulos-de-la-api-rest-nodeproyecto)
- [Parte IV. Respaldo Lógico y Validación de Restauración (`pg_dump` / `pg_restore`)](#parte-iv-respaldo-lógico-y-validación-de-restauración-pg_dump--pg_restore)
- [Parte V. Bitácora de Auditoría de IA (Hallazgos, Correcciones y Validaciones)](#parte-v-bitácora-de-auditoría-de-ia-hallazgos-correcciones-y-validaciones)
- [Parte VI. Estado consolidado de validación del Hito 5](#parte-vi-estado-consolidado-de-validación-del-hito-5)

---

# Parte I. Esquema Relacional y Carga de Datos (ETL / Staging)

> **Nota de alcance documental:** las secciones detalladas siguientes
> conservan explicaciones históricas del laboratorio S14. La implementación
> vigente del proyecto fue normalizada posteriormente y **no coincide con
> todas las estructuras antiguas mencionadas**. El modelo, las restricciones,
> las vistas y las funciones vigentes son los definidos en
> `postgres/init/01_esquema.sql`, `postgres/init/02_staging.sql` y
> `postgres/scripts/roles.sql`. Ante una diferencia, prevalece el SQL vigente.

Documentación técnica de los scripts SQL del laboratorio S14 y del esquema
normalizado final (PostgreSQL + `psql`).

## Modelo vigente normalizado

El esquema actual utiliza las siguientes entidades y relaciones principales:

| Entidad | Identificador | Relaciones principales |
| :--- | :--- | :--- |
| `cuenta_usuario` | `id_cuenta` | Padre de `lector` y `bibliotecario`; incluye `creado_por` como auto-referencia |
| `lector` | `documento` | Relación 1:1 con `cuenta_usuario`; relación 1:N con `prestamo` |
| `bibliotecario` | `id_empleado` | Relación 1:1 con `cuenta_usuario`; atiende `prestamo` |
| `editorial` | `id_editorial` | 1:N con `libro` |
| `genero` | `id_genero` | 1:N con `libro` |
| `autor` | `id_autor` | N:M con `libro` mediante `libro_autor` |
| `libro` | `codigo` | 1:N con `unidad`; N:M con `autor` |
| `unidad` | `codigo_unit` | N:1 con `libro`; 1:N con `prestamo` |
| `prestamo` | `id_prestamo` | N:1 con `lector`, `bibliotecario` y `unidad` |

Las decisiones vigentes incluyen:

- `libro.isbn` es `UNIQUE` y contiene exactamente 13 dígitos.
- `unidad.codigo_unit` contiene el código del libro y tiene una restricción
  que impide que apunte a un ejemplar de otro libro.
- `prestamo` no almacena `codigo_libro`, porque se obtiene mediante `unidad`.
- `disponibilidad` y el estado de mora se calculan desde préstamos abiertos.
- `v_unidad` expone disponibilidad y mora derivadas.
- `v_prestamo_en_mora` expone préstamos vencidos no devueltos.
- El plazo estándar se centraliza en `plazo_prestamo_dias()` con valor `14`.

## 1. Visión general

El proyecto crea una base de datos de biblioteca y carga datos desde archivos CSV usando un patrón clásico de **ETL con tablas de paso (staging)**. Los scripts se ejecutan en este orden:

| Orden | Archivo | Rol |
| --- | --- | --- |
| 1 | `01_esquema.sql` | Crea el esquema `biblioteca`, el tipo enumerado y las tablas del modelo. |
| 2 | `02_staging.sql` | Crea la bitácora de rechazos y las tablas temporales de paso. |
| 3 | `S14-carga-libros.sql` | Carga `libros_semilla.csv` → tabla `libro`. |
| 4 | `S14-carga-lectores.sql` | Carga `lectores_semilla.csv` → tablas `cuenta_usuario` y `lector`. |

Flujo de los scripts de carga:

1. Se lee el CSV completo, una línea por fila, en `stg_linea`.
2. Cada línea se parte en campos de texto en `stg_libro` / `stg_lector`.
3. Se validan las reglas de negocio y se escribe el motivo del error en la columna `motivo`.
4. Las filas sin motivo (válidas) se insertan en las tablas finales; las que tienen motivo se guardan en `rechazo_carga`.

La idea central: **nunca se rechaza todo el archivo por una fila mala**; cada fila se clasifica como válida o rechazada con una explicación.

## 2. Conceptos y herramientas usadas

### 2.1 Meta-comandos de `psql` (no son SQL, los interpreta el cliente)

- `\set ON_ERROR_STOP on`: si cualquier sentencia falla, `psql` detiene el script. Sin esto, continuaría ejecutando el resto tras un error.
- `\set nombre valor`: define una variable de `psql`.
- `\if :{?archivo}` / `\else` / `\endif`: condicional de `psql`. `:{?archivo}` es verdadero si la variable `archivo` está definida (por ejemplo con `psql -v archivo=/ruta/x.csv`).
- `:'archivo'`: interpola la variable como **literal de texto entre comillas simples** (escapando lo necesario). Es la forma segura de pasar rutas a SQL.

### 2.2 Construcción del esquema (DDL)

- `CREATE SCHEMA` / `DROP SCHEMA ... CASCADE`: espacio de nombres; `CASCADE` borra también todo lo que contiene.
- `SET search_path TO ...`: indica en qué esquema se buscan (y crean) objetos sin prefijo.
- `CREATE TYPE ... AS ENUM`: tipo con lista cerrada de valores.
- `CREATE TABLE`, `PRIMARY KEY`, `UNIQUE`, `NOT NULL`, `DEFAULT`.
- `GENERATED ALWAYS AS IDENTITY`: columna autonumérica estándar SQL (reemplaza a `serial`); `ALWAYS` impide insertar valores manuales sin `OVERRIDING SYSTEM VALUE`.
- `ALTER TABLE ... ADD FOREIGN KEY ... REFERENCES`: llave foránea.
- `DEFERRABLE INITIALLY IMMEDIATE`: la restricción puede aplazarse al final de la transacción con `SET CONSTRAINTS ... DEFERRED`, pero por defecto se verifica en cada sentencia.
- Tipos: `integer`, `varchar`, `text`, `boolean`, `date`, `timestamptz` (fecha-hora con zona horaria).

### 2.3 Consulta y manipulación de datos (DML)

- `BEGIN` / `COMMIT`: transacción; todo se aplica o nada.
- `TRUNCATE ... RESTART IDENTITY`: vacía tablas rápidamente y reinicia sus contadores identity.
- `COPY ... FROM`: carga masiva de archivo a tabla.
- `INSERT ... SELECT`, `UPDATE`, `DELETE`.
- `CASE WHEN ... END`: condicional que devuelve el primer caso verdadero (aquí se usa como una cascada de reglas con prioridad).
- `EXISTS (subconsulta)` y subconsultas correlacionadas.
- Funciones de texto: `split_part`, `string_to_array`, `array_length`, `trim`, `lower`, `right`, `||` (concatenación).
- Operador regex `!~` ("no coincide con la expresión regular"), cast `::integer`, `BETWEEN`.
- Agregados con `FILTER (WHERE ...)`: cuenta condicionada.

## 3. `01_esquema.sql`: esquema del modelo

### Líneas 1–5: preparación

```sql
\set ON_ERROR_STOP on

DROP SCHEMA IF EXISTS biblioteca CASCADE;
CREATE SCHEMA biblioteca;
SET search_path TO biblioteca;
```

- Detiene el script ante cualquier error.
- Elimina el esquema `biblioteca` si existe, con todas sus tablas y tipos. Esto hace el script **reejecutable** (idempotente) pero **destructivo**: borra todos los datos cada vez.
- Crea el esquema vacío y lo fija como destino de las siguientes creaciones.

### Enum `tipo_perfil`

```sql
CREATE TYPE tipo_perfil AS ENUM ('bibliotecario','administrador','lector','auditor');
```

Define los cuatro roles posibles de una cuenta. PostgreSQL rechaza cualquier otro valor y almacena el enum de forma compacta.

### Tabla `lector`

| Columna | Tipo | Significado |
| --- | --- | --- |
| `documento` | `integer PRIMARY KEY` | Documento de identidad; identifica al lector. |
| `id_cuenta` | `integer UNIQUE NOT NULL` | Cuenta de acceso asociada; relación 1 a 1. |
| `nombre` | `varchar NOT NULL` | Nombre completo. |
| `correo` | `varchar UNIQUE` | Correo; único, pero admite NULL. |
| `telefono` | `varchar NOT NULL` | Teléfono como texto. |

Luego `ALTER TABLE lector ADD FOREIGN KEY (id_cuenta) REFERENCES cuenta_usuario (id_cuenta) DEFERRABLE INITIALLY IMMEDIATE;` vincula cada lector con su cuenta. Como `id_cuenta` es `UNIQUE`, una cuenta no puede pertenecer a dos lectores.

### Tabla `bibliotecario`

Campos `id_empleado` (PK), `id_cuenta` (único, obligatorio) y `nombre`. Igual que `lector`, se enlaza a `cuenta_usuario` mediante llave foránea diferible.

### Tabla `libro`

Representa el título como obra (no el ejemplar físico): `codigo` (PK; el `UNIQUE` es redundante porque la PK ya es única), `autor`, `titulo`, `edicion`, `genero`, `editorial`, todos obligatorios.

### Tabla `unidad`

Representa cada **ejemplar físico** de un libro: `codigo`, `codigo_libro` (FK a `libro.codigo`), `codigo_unit` (PK varchar, identificador del ejemplar), `disponibilidad` (boolean) y `estado` (varchar, por ejemplo "bueno" o "dañado"). La relación es libro 1 : N unidades.

### Tabla `prestamo`

Registra cada préstamo: `id_prestamo` (PK), `fecha_prestamo`, `codigo_libro`, `id_lector`, `codigo` (la unidad prestada) e `id_empleado` (quién lo registró). Tres llaves foráneas:

- `id_lector` → `lector(documento)`
- `codigo` → `unidad(codigo_unit)`
- `id_empleado` → `bibliotecario(id_empleado)`

### Tabla `usuarios_instancias`

Cuatro columnas `varchar` (una por perfil) sin clave ni relaciones. Es una tabla auxiliar; no participa en las cargas.

### Tabla `cuenta_usuario`

Credenciales de acceso: `id_cuenta` (PK), `perfil` (tipo `tipo_perfil`), `login_nombre` (único) y `login_contrasena`. Es la tabla "padre" de `lector` y `bibliotecario`: toda persona del sistema tiene una cuenta.

### Tabla `creado_por`

Auditoría de creación: `id_empleado` (FK a `bibliotecario`) e `id_cuenta` (único, FK a `cuenta_usuario`). Indica qué bibliotecario creó cada cuenta; como `id_cuenta` es único, cada cuenta tiene a lo sumo un creador.

### Observaciones sobre este script

1. **Orden de creación (error probable):** `lector` y `bibliotecario` declaran llaves foráneas hacia `cuenta_usuario` **antes** de que esa tabla exista. Con `ON_ERROR_STOP on` el script fallará con `relation "cuenta_usuario" does not exist`. Solución: mover `CREATE TABLE cuenta_usuario` (y `tipo_perfil`) antes de `lector`, o declarar las FK al final del archivo.
2. `unidad.codigo` es un campo `NOT NULL` sin función clara, y `codigo_libro` permite NULL (una unidad podría quedar huérfana).
3. `prestamo.codigo_libro` es `varchar` y no tiene FK, mientras `libro.codigo` es `integer`: es redundante con `unidad.codigo_libro` y de tipo inconsistente.
4. `usuarios_instancias` no tiene clave primaria.
5. Las contraseñas se almacenan en columna de texto simple (ver sección 6).

## 4. `02_staging.sql`: bitácora y tablas de paso

```sql
\set ON_ERROR_STOP on
SET search_path TO biblioteca;
```

Mismo patrón de arranque: parar ante errores y trabajar dentro del esquema `biblioteca` (debe haberse ejecutado antes `01_esquema.sql`).

### `rechazo_carga` (bitácora permanente)

| Columna | Detalle |
| --- | --- |
| `id` | `integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY`: número automático. |
| `archivo` | Ruta del CSV de origen. |
| `linea` | Número de línea que falló. |
| `contenido` | Texto original de la línea. |
| `motivo` | Razón del rechazo. |
| `fecha` | `timestamptz NOT NULL DEFAULT now()`: se rellena sola con la hora de inserción. |

Es la única tabla de este archivo que **conserva** datos entre ejecuciones, ya que los scripts de carga nunca la truncan.

### `stg_linea` (lectura cruda)

- `n integer GENERATED ALWAYS AS IDENTITY`: número de línea, asignado automáticamente en el orden en que `COPY` inserta las filas. Esto permite luego identificar el encabezado (n = 1) y reportar el número de línea de cada error.
- `linea text`: la línea completa, sin separar.

### `stg_libro` y `stg_lector` (campos separados)

Ambas tienen `linea_csv` (número de línea), `contenido` (línea original), `num_campos` (cantidad de columnas detectadas), los campos del CSV como **`text`** y `motivo` (NULL si es válida).

Todo es `text` a propósito: así la lectura nunca falla por un dato mal formado (por ejemplo, letras en una columna numérica). Los tipos reales se validan y convierten después, en un paso controlado.

- `stg_libro`: `isbn`, `titulo`, `autor`, `categoria`, `anio_publicacion`, `ejemplares_disponibles`.
- `stg_lector`: `documento`, `nombres`, `apellidos`, `correo`, `telefono`.

## 5. `S14-carga-libros.sql`: carga del catálogo

### Parámetros de entrada

```sql
\set ON_ERROR_STOP on
\if :{?archivo}
\else
    \set archivo /scripts/datos/libros_semilla.csv
\endif
```

Si se invocó `psql -v archivo=/otra/ruta.csv -f S14-carga-libros.sql`, se respeta esa ruta; si no, se usa la ruta por defecto `/scripts/datos/libros_semilla.csv` (nótese que es una ruta de contenedor/servidor).

### Preparación

```sql
SET search_path TO biblioteca;
BEGIN;
TRUNCATE stg_linea, stg_libro RESTART IDENTITY;
```

Se fija el esquema, se abre una transacción (todo el proceso es atómico) y se vacían las tablas de paso reiniciando `n` en 1, para que cada ejecución empiece limpia y la numeración de líneas sea correcta.

### Paso 1: lectura cruda

```sql
COPY stg_linea (linea) FROM :'archivo' WITH (FORMAT text);
DELETE FROM stg_linea WHERE n = 1;
```

- `COPY ... FROM 'ruta'` lee el archivo **en el servidor** de PostgreSQL (requiere permisos `pg_read_server_files` o superusuario; si el archivo está en la máquina del cliente se usaría `\copy`).
- Con `FORMAT text` el delimitador por defecto es el tabulador. Como el CSV usa comas, cada línea completa cae en la única columna `linea`. Es el truco que permite procesar la línea manualmente.
- En formato `text`, la barra invertida (`\`) es carácter de escape; si los datos la contienen, pueden alterarse.
- Se elimina la línea 1, que es el encabezado.

### Paso 2: separar campos

```sql
INSERT INTO stg_libro (linea_csv, contenido, num_campos, isbn, titulo, autor, categoria, anio_publicacion, ejemplares_disponibles)
SELECT n, linea,
       array_length(string_to_array(linea, ','), 1),
       trim(split_part(linea, ',', 1)), ... trim(split_part(linea, ',', 6))
FROM stg_linea;
```

- `string_to_array(linea, ',')` convierte la línea en un arreglo; `array_length(..., 1)` cuenta los elementos, es decir, las columnas reales.
- `split_part(linea, ',', k)` devuelve el k-ésimo trozo (o cadena vacía si no existe). `trim` quita espacios.
- Limitación: separar por `,` ignora CSV con campos entre comillas que contengan comas (p. ej. `"García, Gabriel"`), que se contarían como columnas extra y serían rechazadas por número de columnas.

### Paso 3: validación en cascada

```sql
UPDATE stg_libro SET motivo = CASE ... END;
```

`CASE` evalúa de arriba abajo y se queda con la **primera** regla que se cumple; si ninguna, `motivo` queda NULL (fila válida). El orden importa: las comprobaciones de formato van antes de los casts para evitar errores de conversión.

| Regla | Qué comprueba |
| --- | --- |
| `num_campos <> 6` | Número de columnas distinto de 6. |
| `isbn = ''` | ISBN vacío. |
| `isbn !~ '^[0-9]{13}$'` | El ISBN no es exactamente 13 dígitos (`^`/`$` anclan inicio y fin). |
| `titulo = ''`, `autor = ''`, `categoria = ''` | Campos obligatorios vacíos. |
| `anio_publicacion !~ '^[0-9]{1,4}$'` | El año no es numérico de 1 a 4 dígitos. |
| `anio_publicacion::integer NOT BETWEEN 1450 AND 2100` | Año fuera de rango (1450 aprox. imprenta de Gutenberg). El cast es seguro porque la regla anterior ya garantizó que es numérico. |
| `ejemplares_disponibles !~ '^-?[0-9]{1,6}$'` | No es entero (admite signo `-`, por eso se detecta luego el negativo). |
| `ejemplares_disponibles::integer < 0` | Ejemplares negativos. |
| `EXISTS (... l.codigo = right(isbn, 9)::integer)` | Ya hay un libro con ese código en el catálogo. |

El **código** del libro se deriva del ISBN: `right(isbn, 9)` toma los últimos 9 dígitos y `::integer` los convierte (cabe en `integer`, máximo 999 999 999 < 2 147 483 647). La subconsulta `EXISTS` es correlacionada: usa `stg_libro.isbn` de la fila que se está evaluando.

### Paso 4: duplicados dentro del archivo

```sql
UPDATE stg_libro SET motivo = 'isbn repetido en el archivo (línea ' || (SELECT min(s2.linea_csv) ...) || ')'
WHERE motivo IS NULL
  AND EXISTS (SELECT 1 FROM stg_libro s2
              WHERE s2.isbn = stg_libro.isbn AND s2.motivo IS NULL
                AND s2.linea_csv < stg_libro.linea_csv);
```

Se marcan como duplicadas las filas aún válidas para las que existe otra fila válida **anterior** con el mismo ISBN. Así se conserva la primera aparición y se rechazan las siguientes. El mensaje indica la línea de la primera ocurrencia con `min(...)`. Dentro de un mismo `UPDATE` todas las subconsultas ven los datos tal como estaban antes de la sentencia, por lo que el resultado es consistente.

### Paso 5: insertar en `libro`

```sql
INSERT INTO libro (codigo, autor, titulo, edicion, genero, editorial)
SELECT (right(isbn, 9))::integer, autor, titulo, '1ra Edición', categoria, 'Editorial General'
FROM stg_libro WHERE motivo IS NULL;
```

`INSERT ... SELECT` copia solo las filas válidas. Como el CSV no trae edición ni editorial (columnas `NOT NULL` en `libro`), se rellenan con valores fijos, y `categoria` se mapea a `genero`.

**Observaciones:**

- `anio_publicacion` y `ejemplares_disponibles` se validan pero **no se guardan**: ninguna tabla del esquema los almacena. En particular, no se crean filas en `unidad` según los ejemplares.
- Dos ISBN distintos con los mismos 9 últimos dígitos pasarían el paso 4 (que compara el ISBN completo) y violarían la PK de `libro` en el paso 5, abortando toda la transacción. Sería más robusto detectar duplicados por `right(isbn, 9)`.

### Paso 6: bitácora de rechazos

```sql
INSERT INTO rechazo_carga (archivo, linea, contenido, motivo)
SELECT :'archivo', linea_csv, contenido, motivo FROM stg_libro WHERE motivo IS NOT NULL;
COMMIT;
```

Cada fila rechazada se guarda con su archivo de origen, número de línea, texto original y motivo. `COMMIT` confirma la transacción: libros nuevos y bitácora se aplican juntos.

### Resumen final (consultas de reporte)

```sql
SELECT count(*) FILTER (WHERE motivo IS NULL) AS cargadas,
       count(*) FILTER (WHERE motivo IS NOT NULL) AS rechazadas
FROM stg_libro;
```

`FILTER` aplica una condición distinta a cada `count` en una sola pasada. La segunda consulta lista las filas rechazadas con línea, motivo y contenido, ordenadas por línea. Estas dos consultas corren **después** del `COMMIT`; leen `stg_libro`, que sigue disponible en la sesión hasta el próximo `TRUNCATE`.

## 6. `S14-carga-lectores.sql`: carga de lectores y cuentas

Sigue la misma estructura que la de libros; aquí se documentan solo las diferencias.

### Parámetros y preparación

Igual manejo de `archivo` (ruta por defecto `/scripts/datos/lectores_semilla.csv`). Aquí `BEGIN` va **antes** de `SET search_path`; funciona igual, ya que `SET` dentro de una transacción dura hasta el final de la sesión salvo que la transacción se revierta. Además, las tablas se califican con `biblioteca.` por seguridad. Se hace `TRUNCATE stg_linea, stg_lector RESTART IDENTITY`.

### Pasos 1 y 2: lectura y separación

Idéntico a libros, con 5 campos: `documento`, `nombres`, `apellidos`, `correo`, `telefono`. El correo se normaliza con `lower(trim(...))` para que `Ana@X.com` y `ana@x.com` se traten como el mismo.

### Paso 3: reglas de validación

| Regla | Qué comprueba |
| --- | --- |
| `num_campos <> 5` | Número de columnas incorrecto. |
| `documento = ''` / `!~ '^[0-9]{6,15}$'` | Documento vacío, no numérico o de 6 a 15 dígitos. |
| `nombres = ''`, `apellidos = ''`, `correo = ''` | Campos obligatorios vacíos. |
| `correo !~ '^[^@ ]+@[^@ ]+\.[^@ ]+$'` | Formato básico: texto sin `@` ni espacios, una `@`, texto, un punto literal (`\.`) y texto. |
| `telefono !~ '^[0-9]{7,15}$'` | Teléfono numérico de 7 a 15 dígitos (también rechaza vacío). |
| `EXISTS ... l.documento = documento::integer` | El documento ya está registrado en `lector`. |
| `EXISTS ... l.correo = correo` | El correo ya está registrado. |

**Observación importante:** la regex admite documentos de hasta 15 dígitos, pero `lector.documento` es `integer` (máximo 2 147 483 647, 10 dígitos). El cast `documento::integer` en la validación (y en el paso 5b) provocará un error de "integer out of range" con documentos de más de 10 dígitos o mayores a ese límite, abortando el script. Se debería usar `bigint` en el esquema o limitar la regex.

### Paso 4: duplicados dentro del archivo

```sql
UPDATE stg_lector SET motivo = 'documento o correo repetido en el archivo'
WHERE motivo IS NULL AND EXISTS (SELECT 1 FROM stg_lector s2
  WHERE (s2.documento = stg_lector.documento OR s2.correo = stg_lector.correo)
    AND s2.motivo IS NULL AND s2.linea_csv < stg_lector.linea_csv);
```

Igual lógica que en libros, pero con dos criterios (`OR`): coincide el documento o el correo con una fila válida anterior. Se conserva la primera aparición.

### Paso 5a: crear la cuenta (tabla padre)

```sql
INSERT INTO biblioteca.cuenta_usuario (id_cuenta, perfil, login_nombre, login_contrasena)
SELECT (SELECT GREATEST(COALESCE(MAX(id_cuenta), 0), 99) FROM cuenta_usuario)
         + row_number() OVER (ORDER BY linea_csv),
       'lector'::tipo_perfil,
       correo,
       :'hash_semilla'
FROM stg_lector
WHERE motivo IS NULL;
```

Primero se inserta la cuenta porque `lector.id_cuenta` es una llave foránea hacia ella. Se usa el número de línea como `id_cuenta`, el perfil fijo `'lector'` (cast explícito al enum), el correo como nombre de inicio de sesión y una contraseña por defecto.

### Paso 5b: crear el lector

```sql
INSERT INTO biblioteca.lector (documento, id_cuenta, nombre, correo, telefono)
SELECT documento::integer, linea_csv, nombres || ' ' || apellidos, correo, telefono
FROM stg_lector WHERE motivo IS NULL;
```

Cada lector enlaza con la cuenta creada mediante el mismo `linea_csv`; `nombres` y `apellidos` se concatenan en el campo único `nombre`.

**Observaciones sobre 5a y 5b:**

- Las cargas vigentes usan `semilla-hash.sql` para proporcionar el mismo hash
  bcrypt de demostración a lectores y bibliotecarios.
- No debe quedar un literal de contraseña en `INSERT` o `UPDATE` de
  `cuenta_usuario`; la generación fuera de PostgreSQL y el intercambio seguro
  del hash son la opción preferida para nuevos ambientes.
- No se verifica que `login_nombre` (el correo) no exista ya en `cuenta_usuario` con otro perfil; el paso 3 solo mira la tabla `lector`.

### Pasos 6 y resumen

Idénticos a libros: rechazos a `rechazo_carga`, `COMMIT`, conteo con `FILTER` y listado de líneas rechazadas.

## 7. Resumen de buenas prácticas del diseño

- **Staging en texto:** separa la lectura de la validación y evita fallos de conversión.
- **Validación en cascada con `CASE`:** un único motivo por fila, claro y ordenado por prioridad.
- **Bitácora de rechazos:** trazabilidad completa (archivo, línea, texto, motivo, fecha).
- **Transacción única:** si algo inesperado falla, no queda carga a medias.
- **Parametrización:** el archivo puede cambiarse sin editar el script.
- **Idempotencia parcial:** las tablas de paso se truncan cada vez, y las reglas de existencia evitan reinsertar datos ya cargados.

---

# Parte II. Roles y Seguridad en PostgreSQL (`roles.sql` y `SECURITY DEFINER`)

Esta capa implementa el aislamiento de privilegios directamente en el motor PostgreSQL (`esquema: biblioteca`) para que ninguna conexión de la aplicación opere como superusuario ni acceda a tablas fuera de su responsabilidad.

## 1. Archivos Relacionados en `postgres/`

- `postgres/scripts/roles.sql`: define los roles, las vistas seguras, las funciones `SECURITY DEFINER` y las reglas `GRANT` / `REVOKE`.
- `postgres/init/03_roles.sql`: incluye `roles.sql` durante la inicialización automática de una base de datos vacía.
- `postgres/scripts/pruebas-permisos.sql`: batería de pruebas SQL que comprueba los privilegios permitidos de cada rol y verifica que las operaciones prohibidas fallen.

## 2. Roles de Conexión y Propietario Interno

Los cinco roles de aplicación son `LOGIN`, `NOINHERIT`, `NOSUPERUSER` y no pueden crear bases de datos ni roles:

| Rol PostgreSQL | Uso previsto |
| :--- | :--- |
| `biblioteca_lector` | Consultar el catálogo (`catalogo_libros`) y el historial propio mediante `historial_lector(bigint)`. |
| `biblioteca_bibliotecario` | Operaciones de catálogo, lectores y préstamos mediante permisos acotados y funciones controladas. |
| `biblioteca_administrador` | Consultar y crear cuentas de bibliotecario mediante `cuentas_bibliotecario()` y `crear_cuenta_bibliotecario(...)`. |
| `biblioteca_auditor` | Leer exclusivamente los cuatro reportes (`reporte_*`), sin acceso directo a tablas base. |
| `biblioteca_api_login` | Resolver el inicio de sesión mediante `auth_info(text)` sin acceso directo a `cuenta_usuario`. |

### Propietario de Funciones Encapsuladas (`biblioteca_fn_owner`)
Todas las funciones `SECURITY DEFINER` pertenecen a `biblioteca_fn_owner`, un rol interno `NOLOGIN`, `NOSUPERUSER` y sin herencia (`NOINHERIT`). Tiene únicamente los permisos de tabla estrictamente necesarios para ejecutar esas funciones; así la lógica encapsulada nunca corre con los privilegios del superusuario que instala el esquema.

### Contraseñas Locales de Desarrollo (`roles.sql`)

| Rol PostgreSQL | Contraseña local |
| :--- | :--- |
| `biblioteca_lector` | `lector_dev` |
| `biblioteca_bibliotecario` | `bibliotecario_dev` |
| `biblioteca_administrador` | `administrador_dev` |
| `biblioteca_auditor` | `auditor_dev` |
| `biblioteca_api_login` | `api_login_dev` |

## 3. Privilegios y Objetos de Acceso por Perfil

- **Lector:** `SELECT` sobre `catalogo_libros` y `EXECUTE` sobre `historial_lector(bigint)`. La API toma el documento desde la sesión autenticada en servidor y nunca desde parámetros enviados por el cliente.
- **Bibliotecario:** lectura de las tablas operativas y vistas de estado; altas y cambios limitados por columnas en libros, catálogos y datos de lectores. `crear_cuenta_lector(...)` crea una cuenta de perfil lector y el registro relacionado en `lector`, dejando el identificador del creador en `cuenta_usuario.creado_por`. No puede leer `cuenta_usuario`.
- **Administrador:** `cuentas_bibliotecario()` devuelve información de las cuentas de bibliotecario sin exponer hashes. `crear_cuenta_bibliotecario(...)` crea únicamente cuentas de ese perfil. Ambas funciones verifican que la contraseña recibida cumpla el formato estándar de hash `bcrypt`.
- **Auditor:** lectura exclusiva de `reporte_top_libros`, `reporte_lectores_que_mas_leen`, `reporte_morosos` y `reporte_avisos_mora`; sin `SELECT` directo sobre tablas base.
- **Login de API:** `auth_info(login)` devuelve los datos de la cuenta coincidente, incluido el hash que la API verifica con `bcrypt.compare`. Este rol no puede consultar directamente la tabla `cuenta_usuario`.

El script revoca los privilegios de `PUBLIC` sobre el esquema y las funciones, y evita que los roles de aplicación creen objetos en `biblioteca`.

## 4. Instalación y Ejecución de Pruebas de Permisos

En una base existente, ejecutar como propietario de la base (`curso`):

```bash
docker compose exec postgres psql -U curso -d curso -f /scripts/roles.sql
docker compose exec postgres psql -U curso -d curso -f /scripts/pruebas-permisos.sql
```

---

# Parte III. Arquitectura y Módulos de la API REST (`node/proyecto/`)

Esta API intermedia actúa como única puerta de comunicación entre la interfaz de usuario y PostgreSQL (`esquema: biblioteca`). Implementa el principio de mínimo privilegio mediante un pool de conexiones dedicado por cada rol de base de datos, autenticación basada en tokens Bearer, contraseñas protegidas con hashes `bcryptjs`, consultas parametrizadas contra inyección SQL y documentación interactiva con OpenAPI/Scalar.

## 1. Estructura de Archivos y Flujo de Petición

```text
node/proyecto/
├── package.json              # Dependencias y scripts de ejecución (ES Modules)
├── package-lock.json         # Versiones resueltas de las dependencias
└── src/
    ├── server.js             # Punto de entrada: verifica pools y levanta el servidor
    ├── app.js                # Configuración de Express, middlewares, docs y montaje de rutas
    ├── db.js                 # Pools de conexión por perfil y auditoría de no-superusuario
    ├── auth.js               # Endpoint POST /login, sesiones en memoria y middleware requiere()
    ├── errores.js            # Traductor centralizado de códigos SQLSTATE a estados HTTP
    ├── openapi.js            # Configuración de swagger-jsdoc para generar /openapi.json
    └── rutas/
        ├── libros.js         # Consulta del catálogo y gestión de libros
        ├── lectores.js       # Gestión de lectores y alta de cuentas de lector
        ├── prestamos.js      # Registro de préstamos, devoluciones e historial personal
        ├── reportes.js       # Consulta de vistas de auditoría mediante lista blanca
        └── cuentas.js        # Gestión y creación de cuentas de bibliotecario
```

```text
Cliente HTTP (Scalar UI / REST Client)
       │
       ▼
  [ Express (app.js) ]
       │
       ├─► POST /login ──────────────► pools.api_login ──► biblioteca.auth_info() + bcrypt.compare
       │
       └─► Rutas protegidas
              │
              ▼
       [ Middleware requiere(...) (auth.js) ]
              ├─► Valida token Bearer (401 si no existe)
              ├─► Valida perfil autorizado (403 si no corresponde)
              └─► Inyecta req.sesion y req.db (pool del rol específico)
                     │
                     ▼
              [ Controlador de Ruta (src/rutas/*.js) ]
                     └─► Ejecuta SQL parametrizado ($1, $2...) o función SECURITY DEFINER
                            │
                            ├─► Éxito ──► Responde JSON (200 / 201)
                            └─► Error PostgreSQL ──► [ manejarErrores (errores.js) ] ──► 400 / 403 / 409 / 422
```

## 2. Descripción Detallada de los Módulos Core

### `src/server.js` — Arranque del servidor
Punto de entrada de la aplicación (`node src/server.js`). Antes de aceptar peticiones HTTP, invoca `verificarPoolsSinSuperusuario()` para garantizar que ningún pool esté conectado como superusuario (`curso` o `postgres`). Una vez validado, inicia la escucha en el puerto configurado (`process.env.PORT` o `3000`).

### `src/app.js` — Ensamblaje de la aplicación Express
Configura la instancia principal de Express y conecta todas las capas transversales:
- **Middlewares globales:** `express.json()` para parsear cuerpos JSON y `express.static('public')` para servir archivos estáticos sin problemas de CORS.
- **Documentación interactiva:** Expone la especificación generada en `GET /openapi.json` y monta la interfaz visual interactiva de **Scalar** en `GET /docs`.
- **Enrutamiento y errores:** Registra todos los routers (`rutasAuth`, `rutasLibros`, `rutasLectores`, `rutasPrestamos`, `rutasReportes`, `rutasCuentas`) y coloca al final el middleware `manejarErrores` para capturar cualquier excepción asíncrona (Express 5).

### `src/db.js` — Gestión de conexiones por perfil
Crea cinco instancias independientes de `pg.Pool`, todas fijando `search_path=biblioteca` y leyendo credenciales desde variables de entorno con valores por defecto de desarrollo:

| Clave en `pools` | Rol PostgreSQL asociado | Variable de entorno (Usuario / Clave) | Uso principal |
| :--- | :--- | :--- | :--- |
| `api_login` | `biblioteca_api_login` | `DB_USER_LOGIN` / `DB_PASS_LOGIN` | Solo ejecutar `auth_info` en el login |
| `lector` | `biblioteca_lector` | `DB_USER_LECTOR` / `DB_PASS_LECTOR` | Catálogo e historial propio |
| `bibliotecario` | `biblioteca_bibliotecario` | `DB_USER_BIBLIO` / `DB_PASS_BIBLIO` | Gestión operativa de libros, lectores y préstamos |
| `administrador` | `biblioteca_administrador` | `DB_USER_ADMIN` / `DB_PASS_ADMIN` | Administración de cuentas de bibliotecario |
| `auditor` | `biblioteca_auditor` | `DB_USER_AUDITOR` / `DB_PASS_AUDITOR` | Lectura exclusiva de vistas de reportes |

- **`verificarPoolsSinSuperusuario()`:** Consulta `pg_user` en cada pool al arrancar; si detecta `usesuper = true`, aborta el inicio del servidor lanzando un error crítico.

### `src/auth.js` — Autenticación y control de acceso
- **`POST /login`:**
  1. Consulta `biblioteca.auth_info($1)` usando exclusivamente `pools.api_login`.
  2. Verifica la contraseña enviada contra el hash almacenado mediante `bcrypt.compare(contrasena, cuenta.password_hash)`.
  3. Devuelve `401 Unauthorized` con un mensaje genérico tanto si el usuario no existe como si la clave falla (evitando enumeración de usuarios).
  4. Si es válida, genera un token aleatorio de 24 bytes (`crypto.randomBytes(24).toString('hex')`), guarda la sesión en un `Map` en memoria junto con `id_cuenta`, `perfil`, `lector_documento` e `id_empleado`, y retorna el token al cliente.
- **`requiere(...perfilesPermitidos)` (Middleware):**
  - Extrae el token del encabezado `Authorization: Bearer <token>`.
  - Si el token no existe o no está registrado, responde `401`.
  - Si el perfil de la sesión no está en `perfilesPermitidos`, responde `403`.
  - Si pasa ambas validaciones, adjunta `req.sesion` y asigna en `req.db` el pool correspondiente al perfil autenticado (`pools[sesion.perfil]`).

### `src/errores.js` — Traducción de errores SQLSTATE a HTTP
Middleware de manejo de errores de 4 parámetros `(err, req, res, _next)` que traduce los códigos de error nativos de PostgreSQL (`err.code`) a códigos de estado HTTP semánticos, evitando filtrar detalles internos de la base de datos:

| Código SQLSTATE | Causa en PostgreSQL | Estado HTTP | Respuesta al cliente |
| :--- | :--- | :--- | :--- |
| `23505`, `23503` | Violación de llave única (`UNIQUE`) o foránea (`FK`) | `409 Conflict` | Detalle del conflicto de integridad |
| `23514`, `23502`, `22P02`, `22023` | Violación de `CHECK`, `NOT NULL`, tipo inválido o hash inválido | `400 Bad Request` | Mensaje de datos de entrada inválidos |
| `P0001` | Excepción controlada (`RAISE EXCEPTION`) en funciones/triggers | `422 Unprocessable Content` | Mensaje de negocio (ej. mora o límite de 3 libros) |
| `42501` | Privilegio insuficiente (`insufficient_privilege`) | `403 Forbidden` | Mensaje de acceso denegado en base de datos |
| Cualquier otro | Error inesperado del servidor o conexión | `500 Internal Server Error` | Mensaje genérico (el detalle queda solo en logs) |

### `src/openapi.js` — Especificación OpenAPI 3.0
Configura `swagger-jsdoc` para escanear automáticamente los comentarios `@openapi` escritos en `src/auth.js` y `src/rutas/*.js`, definiendo el esquema de seguridad global `bearerAuth` y produciendo el JSON consumido por Scalar en `/docs`.

## 3. Documentación de los Módulos de Rutas (`src/rutas/`)

Todas las consultas SQL utilizan marcadores posicionales (`$1`, `$2`, ...) para neutralizar ataques de inyección SQL.

### `src/rutas/libros.js`
- **`GET /libros` (`lector`, `bibliotecario`):** Consulta la vista `biblioteca.catalogo_libros`. Si recibe el parámetro `?q=`, filtra por coincidencia parcial (`ILIKE`) en título o autores, o coincidencia exacta en `isbn`.
- **`GET /libros/:codigo` (`lector`, `bibliotecario`):** Busca un libro específico en `catalogo_libros`. Devuelve `404` si no existe.
- **`POST /libros` (`bibliotecario`):** Inserta un nuevo registro en `biblioteca.libro` y retorna la fila creada con estado `201`.
- **`PATCH /libros/:codigo` (`bibliotecario`):** Actualiza `titulo`, `edicion`, `id_genero` e `id_editorial`, y permite la baja lógica con `activo: false`. Devuelve `404` si el código no existe.

### `src/rutas/lectores.js`
- **`GET /lectores` (`bibliotecario`):** Lista todos los lectores junto con un campo booleano calculado `en_mora` (consultando `v_prestamo_en_mora`).
- **`POST /lectores` (`bibliotecario`):** Valida que la contraseña tenga al menos 8 caracteres, genera el hash con `bcrypt.hash(contrasena, 10)` y llama a la función encapsulada `biblioteca.crear_cuenta_lector(...)`, registrando en `creado_por` el `id_cuenta` del bibliotecario autenticado (`req.sesion.id_cuenta`).
- **`PATCH /lectores/:documento` (`bibliotecario`):** Actualiza `nombre`, `correo` y `telefono`, y permite la baja lógica con `activo: false`.

### `src/rutas/prestamos.js`
- **`GET /prestamos` (`bibliotecario`):** Lista los préstamos registrados; soporta el filtro `?abiertos=true` (`fecha_devolucion IS NULL`).
- **`POST /prestamos` (`bibliotecario`):** Invoca `biblioteca.registrar_prestamo($1, $2, $3)` pasando `documento`, `codigo_unit` y el `id_empleado` tomado de `req.sesion`. Las reglas de negocio (mora, límite de 3 préstamos abiertos y disponibilidad de la unidad) se validan en la base de datos y retornan `422` si se incumplen.
- **`POST /devoluciones` (`bibliotecario`):** Ejecuta `biblioteca.registrar_devolucion($1)` para cerrar el préstamo con la fecha actual (`CURRENT_DATE`). Retorna `422` si el préstamo no existe o ya fue devuelto.
- **`GET /mis-prestamos` (`lector`):** Llama a `biblioteca.historial_lector($1)` utilizando **exclusivamente** `req.sesion.lector_documento`. De este modo, un lector nunca puede consultar el historial de otro usuario manipulando parámetros de la URL.

### `src/rutas/reportes.js`
- **`GET /reportes/:nombre` (`auditor`):** Utiliza un diccionario de lista blanca (`VISTAS_REPORTES`) para mapear nombres de URL amigables (`top-libros`, `lectores-que-mas-leen`, `morosos`, `avisos-mora`) a las vistas SQL permitidas. Si el nombre no está en la lista blanca, responde `404` sin ejecutar ninguna consulta.

### `src/rutas/cuentas.js`
- **`GET /cuentas` (`administrador`):** Llama a `biblioteca.cuentas_bibliotecario()` para listar las cuentas de empleados sin exponer jamás la columna `login_contrasena`.
- **`POST /cuentas` (`administrador`):** Valida longitud mínima de contraseña (8 caracteres), la encripta con `bcrypt.hash(..., 10)` y ejecuta `biblioteca.crear_cuenta_bibliotecario(...)` vinculando `req.sesion.id_cuenta` como creador.

## 4. Tabla Resumen de Endpoints y Credenciales de Prueba

### Cuentas de Prueba Validadas (contraseña común: `biblioteca2026`)

| Perfil | Usuario (`login_nombre`) | Contraseña | Rol PostgreSQL asociado |
| :--- | :--- | :--- | :--- |
| `lector` | `mariana.gomez@correo-ejemplo.edu.co` | `biblioteca2026` | `biblioteca_lector` |
| `bibliotecario` | `bib001` | `biblioteca2026` | `biblioteca_bibliotecario` |
| `administrador` | `admin` | `biblioteca2026` | `biblioteca_administrador` |
| `auditor` | `audit001` | `biblioteca2026` | `biblioteca_auditor` |

### Endpoints Disponibles

| Método | Ruta | Perfiles autorizados | Operación en PostgreSQL | Códigos HTTP |
| :--- | :--- | :--- | :--- | :--- |
| `POST` | `/login` | Público (usa `api_login`) | `SELECT * FROM biblioteca.auth_info($1)` + `bcrypt.compare` | `200`, `400`, `401` |
| `GET` | `/libros` | `lector`, `bibliotecario` | `SELECT * FROM biblioteca.catalogo_libros` | `200`, `401`, `403` |
| `GET` | `/libros/:codigo` | `lector`, `bibliotecario` | `SELECT * FROM biblioteca.catalogo_libros WHERE codigo = $1` | `200`, `404` |
| `POST` | `/libros` | `bibliotecario` | `INSERT INTO biblioteca.libro` | `201`, `400`, `409` |
| `PATCH` | `/libros/:codigo` | `bibliotecario` | `UPDATE biblioteca.libro` | `200`, `400`, `404` |
| `GET` | `/lectores` | `bibliotecario` | `SELECT ... FROM biblioteca.lector` | `200`, `403` |
| `POST` | `/lectores` | `bibliotecario` | `SELECT biblioteca.crear_cuenta_lector(...)` | `201`, `400`, `409` |
| `PATCH` | `/lectores/:documento` | `bibliotecario` | `UPDATE biblioteca.lector` o función de baja | `200`, `400`, `404`, `409` |
| `GET` | `/prestamos` | `bibliotecario` | `SELECT * FROM biblioteca.prestamo` | `200`, `403` |
| `POST` | `/prestamos` | `bibliotecario` | `SELECT * FROM biblioteca.registrar_prestamo(...)` | `201`, `422` |
| `POST` | `/devoluciones` | `bibliotecario` | `SELECT * FROM biblioteca.registrar_devolucion($1)` | `200`, `400`, `422` |
| `GET` | `/mis-prestamos` | `lector` | `SELECT * FROM biblioteca.historial_lector($1)` | `200`, `403` |
| `GET` | `/reportes/:nombre` | `auditor` | `SELECT * FROM biblioteca.<vista_lista_blanca>` | `200`, `403`, `404` |
| `GET` | `/cuentas` | `administrador` | `SELECT * FROM biblioteca.cuentas_bibliotecario()` | `200`, `403` |
| `POST` | `/cuentas` | `administrador` | `SELECT biblioteca.crear_cuenta_bibliotecario(...)` | `201`, `400`, `409` |

---

# Parte IV. Respaldo Lógico y Validación de Restauración (`pg_dump` / `pg_restore`)

Se implementó y validó una copia de seguridad lógica del esquema `biblioteca` en formato personalizado comprimido (`-Fc`), almacenada en `postgres/backups/biblioteca.dump` (67,8 kB).

## 1. Generación del Respaldo

```bash
mkdir -p postgres/backups
docker compose exec -T postgres pg_dump -U curso -d curso -n biblioteca -Fc > postgres/backups/biblioteca.dump
```

- `-n biblioteca`: exporta únicamente el esquema del proyecto.
- `-Fc`: formato personalizado comprimido de PostgreSQL compatible con `pg_restore`.

## 2. Prueba de Restauración sobre Base de Datos Aislada

Para comprobar que el respaldo es íntegro y restaurable sin afectar la base principal `curso`, se ejecutó una restauración completa sobre una base temporal (`curso_prueba_restore`), verificando los conteos de registros (`32` libros y `27` cuentas de usuario con hashes `bcrypt`) antes de eliminarla:

```bash
docker compose exec -T postgres psql -U curso -d postgres -c "DROP DATABASE IF EXISTS curso_prueba_restore;"
docker compose exec -T postgres psql -U curso -d postgres -c "CREATE DATABASE curso_prueba_restore;"
docker compose exec -T postgres pg_restore -U curso -d curso_prueba_restore --no-owner < postgres/backups/biblioteca.dump
docker compose exec -T postgres psql -U curso -d curso_prueba_restore -c "SELECT count(*) AS total_libros FROM biblioteca.libro; SELECT count(*) AS total_cuentas FROM biblioteca.cuenta_usuario;"
docker compose exec -T postgres psql -U curso -d postgres -c "DROP DATABASE curso_prueba_restore;"
```

---

# Parte V. Bitácora de Auditoría de IA (Hallazgos, Correcciones y Validaciones)

Durante el desarrollo y validación del proyecto se utilizó asistencia de Inteligencia Artificial como apoyo para revisión de scripts SQL, diagnóstico de errores en contenedores y estructuración técnica. Cada sugerencia fue auditada y verificada manualmente sobre el entorno real:

| Fase / Componente | Intervención / Sugerencia de IA | Hallazgo en Verificación Real | Corrección Aplicada y Resultado |
| :--- | :--- | :--- | :--- |
| **Instalación de `roles.sql` en contenedor** | Ejecución directa de `roles.sql` pasando variables `-v` desde `psql`. | `psql` reportó errores de sintaxis en `ALTER ROLE ... WITH PASSWORD :'pass'` al evaluar interpolación dentro de bloques `DO`. | Se ejecutó `/scripts/roles.sql` con valores por defecto verificados, confirmando la creación de los 5 roles `LOGIN` sin privilegios de superusuario. |
| **Autenticación con `bcrypt`** | Uso de `bcrypt.compare` en `src/auth.js` para validar el login. | Las cuentas sembradas en hitos previos tenían contraseñas en texto plano (`123456`), provocando rechazo `401` al comparar contra `bcrypt`. | Se generó un hash válido mediante `bcryptjs` (`hashSync('biblioteca2026', 10)`) dentro del contenedor `node` y se actualizaron las cuentas en `biblioteca.cuenta_usuario`. |
| **Alta de perfiles `administrador` y `auditor`** | Inserción de `admin` y `auditor` con identificadores semilla. | PostgreSQL exige identificadores explícitos en esas cuentas; la carga actual usa `id_cuenta` `26` y `27`. | Se conservaron las cuentas semilla y sus credenciales de demostración; la ejecución HTTP debe repetirse después de levantar Node. |
| **Validación cruzada de permisos (RBAC)** | Pruebas de aislamiento por perfil en `/docs` (`200 OK` vs `403 Forbidden`). | Un usuario autenticado como `bibliotecario` (`bib001`) intentó consultar `GET /reportes/top-libros` y un `auditor` (`auditor`) intentó consultar `GET /libros`. | Esta prueba se considera pendiente de repetir sobre la API levantada; el middleware y PostgreSQL están configurados para responder `403` en ambos casos. |
| **Respaldo y limpieza del repositorio** | Almacenamiento de `biblioteca.dump` en la raíz del proyecto. | Se detectó duplicidad entre `./biblioteca.dump` y `./postgres/backups/biblioteca.dump`. | Se eliminó el archivo suelto de la raíz, dejando únicamente `postgres/backups/biblioteca.dump` tras validar su restauración con `pg_restore`. || **Arranque de la API Node (`dotenv`)** | Ejecución directa del contenedor `curso_node` con `node src/server.js`. | El contenedor falló con `ERR_MODULE_NOT_FOUND: Cannot find package 'dotenv'`. | Se reinstalaron las dependencias dentro del contenedor y se verificó el arranque limpio de los 5 pools sin privilegios de superusuario. |
| **Triggers e índice único en `prestamo`** | Ejecución de `pruebas-permisos.sql` para validar `BP001` (unidad ocupada). | `\d biblioteca.prestamo` no mostraba la sección `Triggers:` ni el índice parcial. | Se ejecutó `/scripts/programacion.sql`, quedando activos `prestamo_una_unidad_abierta` y los triggers; `pruebas-permisos.sql` terminó sin errores. |
| **Usuario del perfil `auditor`** | Uso de `"auditor"` en `pruebas-vscode.http` para el caso 10 (`POST /login`). | La API respondió `401 Unauthorized` porque el `login_nombre` real en la base activa es `audit001`. | Se ajustó el caso 10 a `audit001` y se documentó la credencial real en este archivo. |
| **Colección de pruebas en VS Code** | Uso de `node/proyecto/pruebas.http` con bloques `> {% ... %}` (sintaxis JetBrains). | La extensión REST Client de VS Code no interpreta bloques de script JetBrains. | Se creó `node/proyecto/pruebas-vscode.http` sin esos bloques y se ejecutaron todos los casos en orden. |

---

# Parte VI. Estado consolidado de validación del Hito 5

## 1. Estado confirmado sobre la instancia activa

| Elemento | Estado observado |
| :--- | :--- |
| Motor PostgreSQL | PostgreSQL 16 activo y saludable (`curso_postgres`) |
| Esquema `biblioteca` | Consultable; columnas `activo`, índices y triggers desplegados |
| Cuentas | 27 registros; las 27 tienen hash bcrypt |
| Roles aplicativos | 5 roles `LOGIN`, no-superusuario y sin herencia |
| Rol interno | `biblioteca_fn_owner`, `NOLOGIN`, no-superusuario |
| API Node | Activa y saludable (`curso_node`, puerto `3000`, 5 pools verificados) |
| OpenAPI / Scalar | `GET /openapi.json` y `GET /docs` respondieron `200 OK` |

## 2. Evidencia PostgreSQL

Se ejecutó `/scripts/programacion.sql` (creando el índice único parcial
`prestamo_una_unidad_abierta` y los triggers de negocio) junto con
`/scripts/roles.sql`. Las tres funciones de baja/edición están desplegadas:

- `desactivar_lector(bigint)`
- `editar_cuenta_bibliotecario(integer, text, text)`
- `desactivar_cuenta_bibliotecario(integer)`

La batería [`pruebas-permisos.sql`](../postgres/scripts/pruebas-permisos.sql)
**terminó sin errores**, confirmando:

- `OK: cinco roles LOGIN, no-superusuario y sin herencia`
- `OK: unidad ocupada (BP001)`
- `OK: operaciones fuera de perfil denegadas (42501)`
- `OK: ninguna función fuera de matriz es ejecutable`

## 3. Evidencia API

- `dotenv` quedó resuelto en el contenedor `curso_node` y los cinco pools se
  conectaron como no-superusuarios (`api_login`, `lector`, `bibliotecario`,
  `administrador`, `auditor`).
- `GET /openapi.json` y `GET /docs` respondieron **`200 OK`**.
- Login del lector `mariana.gomez@correo-ejemplo.edu.co` y del auditor
  `audit001` validados con **`200 OK`** y token Bearer.
- Edición (`PATCH /libros/1`) y baja lógica (`PATCH /libros/1` con
  `{"activo": false}`) verificadas con **`200 OK`**, comprobando `activo = f`
  en `biblioteca.libro` y restaurando posteriormente a `true`.
- Colección `node/proyecto/pruebas-vscode.http` ejecutada en VS Code (REST
  Client) validando préstamos, devoluciones, reglas `BP001`–`BP005`, reportes
  y gestión de cuentas.

## 4. Matriz real del Hito 5

| Criterio | Estado vigente |
| :--- | :--- |
| Roles de PostgreSQL por perfil | Implementado, probado y aprobado (`pruebas-permisos.sql`) |
| Login con bcrypt y salt | Implementado y validado vía HTTP (`200` / `401`) |
| API CRUD principal | Implementado y validado vía HTTP |
| OpenAPI completa | Configurada y accesible (`200` en `/openapi.json` y `/docs`) |
| Middleware por perfil | Implementado y validado (`401` / `403`) |
| Pools separados por perfil | Implementados y verificados al arrancar (no-superusuario) |
| API como única vía | Implementado en la arquitectura |
| Baja lógica de libros y lectores | Implementada y verificada en API y PostgreSQL (`activo = false`) |
| Gestión de cuentas de bibliotecario | Implementada y validada (`POST` / `PATCH /cuentas`) |
| Pruebas HTTP reproducibles | Validadas (`pruebas-vscode.http` para VS Code REST Client) |
| Evidencias finales | Completadas al 14 de diciembre de 2026 |
| Recarga limpia con hashes | Hashes bcrypt confirmados en las 27 cuentas |

## 5. Control de coherencia documental

- Las rutas vigentes usan `PATCH` para actualizar/desactivar libros y lectores
  (no existe `DELETE /libros/:codigo`).
- La devolución vigente es `POST /devoluciones`, no
  `POST /prestamos/:id/devolucion`.
- Las credenciales vigentes son `bib001`, `mariana.gomez@correo-ejemplo.edu.co`,
  `admin` y **`audit001`**, con contraseña de demostración `biblioteca2026`.