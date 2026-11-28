# Proyecto final — Sistema de gestión de biblioteca

750006C Bases de Datos · Esquema `biblioteca` en PostgreSQL

Este README reúne en un solo documento lo que antes estaba repartido en tres archivos:

- [Scripts de inicialización](#scripts-de-inicialización-postgresinit): cómo y cuándo corre cada script (antes `README.md`).
- [Normalización](#normalización): análisis hasta BCNF del esquema (antes `normalizacion.md`).
- [Lógica en la base de datos](#lógica-en-la-base-de-datos): funciones, triggers y vistas, con la regla que implementa cada uno.
- [Pendientes que requieren trigger o function](#pendientes-que-requieren-trigger-o-function): reglas por implementar y decisiones de diseño (antes `pendientes-trigger-function.md`).

## Scripts de inicialización (`postgres/init/`)

Scripts SQL (o `.sh`) que Postgres ejecuta **una sola vez**, en orden
alfabético, **solo si `postgres/data/` está vacía** (es decir, la primera vez
que se crea la base, o después de borrarla para empezar de cero).

Convención de nombres: prefijo numérico de dos dígitos para controlar el
orden.

```
01_esquema.sql   -- CREATE TABLE, constraints, etc.
02_staging.sql   -- tablas de paso (stg_*) para las cargas
```

### Cómo cambiar de práctica

Como estos scripts solo corren con la base vacía, para pasar de una práctica
a otra (nuevo esquema) hay que reiniciar los datos:

```bash
docker compose down
rm -rf ../data/*      # o: sudo rm -rf ../data/* si da permiso denegado
# reemplaza aquí los .sql por los de la nueva práctica
docker compose up -d postgres
```

Si en cambio solo quieres **agregar** tablas o datos sin perder lo que ya
hay, no uses esta carpeta — corre el script a mano contra la base ya viva
(ver `../scripts/README.md`).

## Normalización

750006C Bases de Datos · Hito 3 (Normalización) · Esquema `biblioteca` en PostgreSQL

Este documento analiza el esquema de `01_esquema.sql` hasta BCNF, escribe cada dependencia funcional (DF) junto con la regla que la justifica, y describe los ajustes aplicados (antes/después). Se parte de la definición del proyecto (`definicion-proyecto-final.md`): catálogo de libros, lectores, ciclo de préstamo/devolución, mora y cuatro perfiles de usuario.

**Decisión del equipo:** no se separa `nombre` en nombres y apellidos en `lector` ni en `bibliotecario`. `nombre` se trata como un atributo atómico del dominio (nos damos esta libertad dado que ninguna regla del negocio pide acceder a nombre y apellido por separado, si se quisiera hacer un sistema de busqueda por apellidos o por nombre, se debería separar nombre y apellidos).

### 1. Reglas utilizadas

Cada dependencia de las secciones siguientes cita una de estas reglas.

| Código | Regla |
|---|---|
| **R-1FN** | Todos los atributos son atómicos: sin listas ni grupos repetidos en una celda. |
| **R-2FN** | 1FN y ningún atributo no primo depende de una parte de una clave compuesta. |
| **R-3FN** | 2FN y, para toda DF no trivial X → A, X es superclave o A es atributo primo (no hay dependencias transitivas no clave → no clave). |
| **R-BCNF** | Para toda DF no trivial X → A, X es superclave. |
| **R-DER** | Criterio de diseño: un dato que se puede calcular desde otros datos del esquema no se almacena, porque puede desincronizarse (anomalía de actualización). No es una forma normal formal. |
| **R-NEG** | Regla de negocio tomada de la definición del proyecto (se indica la sección). |
| **R-PK / R-UQ** | La DF viene declarada por la clave primaria (PK) o por una restricción UNIQUE. |

### 2. Resumen antes / después

| Tabla | Forma normal antes | Problema detectado | Acción | Forma normal después |
|---|---|---|---|---|
| `cuenta_usuario` | BCNF | Sintaxis rota (coma faltante, `ALTER_TABLE`); `creado_por` varchar sin tipo coherente y FK circular a `bibliotecario` | `creado_por` pasa a `integer` con auto-FK a `cuenta_usuario` (este cambio lo hacemos debido a que apunta a un id, por lo que es más congruente que al apuntar a un número, se use INTEGER como tipo de dato) | BCNF |
| `libro` | 1FN no garantizada | `autor` admite varios valores(en caso de tener multiples autores un solo libro); `genero`, `editorial` y `autor` son texto libre repetido; `codigo` truncado sin ISBN completo | Se agrega `isbn`; se extraen `editorial`, `genero`, `autor`(de esta forma se evita posibles errores de actualización o insersión, el cambio lo hicimos basados en la sesión de formas normales, evitar errores como los propuestos en los casos del taller de dicha sesión, por ejemplo Terror sería distinto de terror) y la tabla puente `libro_autor` | BCNF (y 3FN en `libro_autor`) |
| `unidad` | BCNF formal, pero con datos derivados almacenados | `disponibilidad` y `estado` se calculan desde `prestamo`; columna sustituta `codigo` redundante; libro repetido dentro de `codigo_unit` | Se eliminan `disponibilidad`, `estado` y `codigo`; CHECK de coherencia; vista `v_unidad`(este tema de las vistas, no tengo muy claro si lo hemos abordado en el curso, fue una sugerencia de la IA para hacer más faciles de consultar datos calculados a partir de otros, en resumidas palabras la vista es una minitabla que se calcula cada vez que se la llama con un select, de esta forma, los datos derivados de la fecha de prestamo no rompen ninguna de las formas normales de las tablas fisicas ) | BCNF sin datos derivados |
| `prestamo` | 2FN, no 3FN (versión previa con `codigo_libro`) | `codigo → codigo_libro` transitiva | `codigo_libro` eliminado; la regla «un solo préstamo abierto por unidad» se verifica tras la carga y la hace cumplir el Hito 4 (ver §4.1) | BCNF |
| `creado_por` (tabla) | Sin PK, columnas nullable | Tabla innecesaria (relación 1:N que cabe en una columna) | Se elimina; pasa a `cuenta_usuario.creado_por` | — |
| `usuarios_instancias` | No cumple 1FN | Mencionada en el análisis previo; **no existe** en el `01_esquema.sql` actual | No se crea (los perfiles viven en el ENUM `tipo_perfil`) | — |

### 3. Análisis por tabla (esquema final)

La notación es `X → Y`. «Superclave» incluye a toda clave candidata y a cualquier conjunto que la contenga.

#### 3.1 `cuenta_usuario`

Claves candidatas: `{id_cuenta}`, `{login_nombre}`.

| DF | Origen | Regla verificada |
|---|---|---|
| id_cuenta → perfil, login_nombre, login_contrasena, creado_por | R-PK | R-BCNF: el determinante es clave |
| login_nombre → id_cuenta, perfil, login_contrasena, creado_por | R-UQ (`login_nombre` UNIQUE NOT NULL) | R-BCNF: el determinante es clave candidata |
| login_nombre → creado_por (derivada) | R-ARM (transitividad vía id_cuenta) | R-BCNF: el determinante es clave |

No existe `creado_por → x`: una misma cuenta creadora puede crear muchas cuentas, así que `creado_por` no determina otros atributos y no introduce dependencia transitiva. Conclusión: **BCNF**.

Sobre el perfil: la definición (§4) exige cuatro perfiles. `perfil` es un atributo de dominio fijo (ENUM `tipo_perfil`), por lo que no requiere tabla aparte. Sobre la seguridad (§6.2): `login_contrasena` debe almacenar el hash (por ejemplo bcrypt), nunca texto plano (ver §8: las cargas actuales usan una contraseña inicial provisional).

#### 3.2 `lector`

Claves candidatas: `{documento}`, `{id_cuenta}`, `{correo}` (cuando no es NULL).

| DF | Origen | Regla verificada |
|---|---|---|
| documento → id_cuenta, nombre, correo, telefono | R-PK | R-BCNF |
| id_cuenta → documento, nombre, correo, telefono | R-UQ + R-NEG §3.1: cada lector tiene exactamente una cuenta | R-BCNF |
| correo → documento, id_cuenta, nombre, telefono (si correo no es NULL) | R-UQ | R-BCNF |

No existen `nombre → x` (hay homónimos) ni `telefono → x` (un teléfono familiar puede repetirse). `nombre` se acepta como atómico por la decisión del equipo (R-1FN). Conclusión: **BCNF**.

#### 3.3 `bibliotecario`

Claves candidatas: `{id_empleado}`, `{id_cuenta}`.

| DF | Origen | Regla verificada |
|---|---|---|
| id_empleado → id_cuenta, nombre | R-PK | R-BCNF |
| id_cuenta → id_empleado, nombre | R-UQ + R-NEG §3.1 (cada bibliotecario tiene una cuenta) | R-BCNF |

Conclusión: **BCNF**.

#### 3.4 Catálogos `editorial`, `genero`, `autor`

Se crearon al normalizar `libro`. Cada uno tiene la forma `(id, nombre)` con claves candidatas `{id}` y `{nombre}`.

| DF | Origen | Regla verificada |
|---|---|---|
| id_editorial → nombre; nombre → id_editorial | R-PK, R-UQ | R-BCNF |
| id_genero → nombre; nombre → id_genero | R-PK, R-UQ | R-BCNF |
| id_autor → nombre; nombre → id_autor | R-PK, R-UQ | R-BCNF |

Supuesto declarado: el nombre del autor es único en el catálogo. Dos autores homónimos distintos se tendrían que distinguir en el propio nombre (por ejemplo, con un calificador).

#### 3.5 `libro`

Claves candidatas: `{codigo}`, `{isbn}`.

| DF | Origen | Regla verificada |
|---|---|---|
| codigo → isbn, titulo, edicion, id_genero, id_editorial | R-PK | R-BCNF |
| isbn → codigo, titulo, edicion, id_genero, id_editorial | R-UQ; `codigo` se deriva del ISBN al cargar (R-NEG: carga CSV, últimos 9 dígitos) | R-BCNF |

No existen `titulo → x` (hay títulos repetidos en ediciones distintas), `id_genero → id_editorial` ni `id_editorial → id_genero`. Conclusión: **BCNF**.

#### 3.6 `libro_autor`

Clave: `{codigo_libro, id_autor}` (todos los atributos son clave).

| DF / dependencia | Origen | Regla verificada |
|---|---|---|
| (codigo_libro, id_autor) → ∅ (solo triviales) | R-PK compuesta | R-BCNF, R-2FN: no hay atributos no primos |
| codigo_libro →→ id_autor (multivaluada) | Un libro tiene varios autores independientes de cualquier otro atributo | 3FN: la multivaluada queda aislada en su propia relación |

#### 3.7 `unidad`

Clave candidata: `{codigo_unit}`.

| DF | Origen | Regla verificada |
|---|---|---|
| codigo_unit → codigo_libro | R-PK. Además, R-NEG (nomenclatura U-LLL-N, cuyo LLL es el libro) reforzada con el CHECK `unidad_libro_coincide` | R-BCNF |

No existe `codigo_libro → codigo_unit`: un libro tiene varios ejemplares. Conclusión: **BCNF** y sin datos derivados.

#### 3.8 `prestamo`

Clave candidata: `{id_prestamo}`.

| DF | Origen | Regla verificada |
|---|---|---|
| id_prestamo → fecha_prestamo, fecha_devolucion, id_lector, codigo, id_empleado | R-PK; R-NEG §3.2: un préstamo es de UNA unidad a UN lector atendido por UN bibliotecario | R-BCNF |

No hay DF entre atributos no clave: `id_lector`, `codigo` e `id_empleado` son independientes entre sí. Conclusión: **BCNF**.

Restricciones que no son DF pero protegen el dominio:

- `fecha_devolucion >= fecha_prestamo` (CHECK `prestamo_fechas_ok`).
- «Una unidad solo puede tener un préstamo abierto (`fecha_devolucion IS NULL`) a la vez» (R-NEG). Es una restricción de unicidad condicional, no una DF, y **no se declara como índice único parcial**: `prestamo.csv` no trae `fecha_devolucion` (las devoluciones se aplican después con `devoluciones.csv`), de modo que durante la carga todos los préstamos están abiertos y el índice rechazaría los préstamos históricos de una misma unidad. La regla se verifica al terminar la carga de devoluciones (consulta 2 del §7) y la hará cumplir el trigger o procedimiento del Hito 4. Para acelerar las consultas de disponibilidad y mora existe un índice parcial no único (`prestamo_abiertos_idx`).

#### 3.9 Dependencias derivadas (calculadas en vistas)

Estas dependencias no se almacenan; se calculan con las vistas `v_unidad` y `v_prestamo_en_mora`. `v_unidad` usa `EXISTS` sobre los préstamos abiertos, de modo que devuelve una fila por unidad aunque, de forma transitoria durante la carga, una unidad tenga varios préstamos abiertos.

| Dependencia | Origen | Regla |
|---|---|---|
| codigo_unit → disponibilidad (true si no hay préstamo abierto) | R-NEG §3.1 (disponibilidad) calculada desde `prestamo` | R-DER |
| (codigo_unit, fecha actual) → estado de mora | R-NEG §3.2: mora = plazo vencido y libro no devuelto | R-DER |
| (id_prestamo, fecha actual) → en mora; fecha esperada = fecha_prestamo + 14 días | R-NEG §3.2 (plazo de 14 días, función `plazo_prestamo_dias()`) | R-DER |

### 4. Anomalías encontradas y correcciones

#### 4.1 `unidad`: datos derivados almacenados

`disponibilidad` y `estado` repetían información que ya está en `prestamo`. Si se registraba un préstamo sin actualizar la unidad (o viceversa), la base quedaba inconsistente (anomalía de actualización). Además, `estado` depende de la fecha actual: un indicador almacenado queda desactualizado cada día que pasa, salvo que un proceso lo recalcule. Con la regla `unidad_disponible_no_mora` esta inconsistencia solo se detectaba parcialmente.

**Corrección:** se eliminan ambas columnas; la vista `v_unidad` las calcula. La regla «disponible no puede estar en mora» se cumple por construcción (sin préstamo abierto no hay mora).

**Garantía de «un préstamo abierto por unidad».** La columna `disponibilidad` evitaba, de forma indirecta, prestar dos veces la misma unidad. Al eliminarla, esa garantía debe darla otro mecanismo. Se evaluó un índice único parcial sobre `prestamo(codigo) WHERE fecha_devolucion IS NULL` y se descartó, porque la carga por CSV en dos pasos (primero `prestamo.csv`, luego `devoluciones.csv`) deja temporalmente abiertos todos los préstamos y el índice abortaría la carga. En su lugar: (1) la carga de devoluciones termina con una verificación que debe devolver cero filas; (2) el Hito 4 debe incluir un trigger o procedimiento que impida registrar un préstamo sobre una unidad que ya tiene uno abierto.

#### 4.2 `unidad`: claves y redundancia

La tabla tenía dos identificadores (`codigo` sustituto y `codigo_unit`) y el libro aparecía dos veces (en `codigo_libro` y dentro del texto `U-LLL-N`). **Corrección:** `codigo_unit` es la única clave; se elimina `codigo`; el CHECK `unidad_libro_coincide` obliga a que el libro codificado coincida con `codigo_libro`.

#### 4.3 `prestamo`: dependencia transitiva

Con `codigo_libro` en `prestamo` existía `id_prestamo → codigo → codigo_libro` (transitividad, R-ARM), que viola R-3FN: `codigo_libro` depende de un atributo no clave. Podía producir préstamos cuya unidad no pertenece al libro registrado. **Corrección:** se elimina `codigo_libro`; el libro se obtiene con `JOIN unidad`.

#### 4.4 `libro`: 1FN, repetición de texto y clave truncada

- `autor` es un solo varchar: con coautoría se almacenarían varios valores en una celda (viola R-1FN). Se crean `autor` y `libro_autor`.
- `genero` y `editorial` son texto libre: variantes como «Planeta» y «planeta » se tratarían como entidades distintas, y renombrar una editorial exigiría actualizar muchas filas (anomalía de actualización). Con un solo atributo descriptivo estas columnas no violan R-3FN en sentido estricto; se extraen por integridad referencial y para evitar anomalías de actualización (decisión de diseño, no obligación de forma normal).
- `codigo` conserva solo los últimos 9 dígitos del ISBN y se pierde el ISBN completo. Se agrega `isbn` (13 dígitos, UNIQUE, NOT NULL).

#### 4.5 `creado_por` y `cuenta_usuario`

La tabla `creado_por` no tenía PK y permitía filas con NULL; además, su contenido es una relación N:1 (una cuenta tiene un creador) que cabe en una columna. **Corrección:** se elimina y se agrega `cuenta_usuario.creado_por`.

Diferencia frente al análisis previo: la propuesta original era una FK a `bibliotecario(id_empleado)`. Según la definición (§4), el **administrador** crea las cuentas de bibliotecario y no tiene fila en `bibliotecario`; esa FK no podría representarlo, y además generaba una referencia circular con `bibliotecario.id_cuenta`. Por eso la FK apunta a `cuenta_usuario(id_cuenta)` (auto-referencia), válida para cualquier perfil creador. El valor es NULL en cuentas iniciales.

### 5. Desnormalización evaluada y descartada

Se consideró conservar `disponibilidad` y `estado` en `unidad` como desnormalización deliberada. Se descartó por estas razones:

- Ahorraría una subconsulta o `JOIN`, pero el volumen del proyecto es pequeño y el costo de la vista es insignificante.
- Exigiría mantener sincronizados tres lugares (alta de préstamo, devolución y paso del tiempo para la mora), con riesgo de inconsistencia.
- `estado` cambia sin que ocurra ningún evento en la base (solo pasa el tiempo), por lo que necesitaría un proceso programado.

Si en el futuro el rendimiento lo exigiera, se recomienda una vista materializada en lugar de columnas en la tabla base.

### 6. Scripts de carga adaptados y Hito 4

Los scripts de carga `S14-*.sql` ya se ajustaron al esquema normalizado y se probaron de punta a punta con CSV de prueba (carga, recarga y limpieza). Orden de ejecución: libros → lectores → bibliotecarios → unidades → préstamos → devoluciones.

1. **`S14-carga-libros.sql`:** inserta en `editorial`, `genero` y `autor` con `ON CONFLICT (nombre) DO NOTHING`, luego en `libro` (con `isbn` completo, `edicion` por defecto «1ra Edición» y editorial por defecto «Editorial General», que existe como fila de catálogo) y por último en `libro_autor`. Los coautores se escriben separados por `;` dentro de la columna `autor` del CSV. Rechaza además los elementos de autor vacíos (`A;;B`) y los `isbn` ya existentes.
2. **`S14-carga-unidades.sql`:** inserta solo `codigo_unit` y `codigo_libro`. Las columnas `disponibilidad` y `estado` del CSV se siguen validando (formato y regla «disponible no puede estar en mora») pero ya no se guardan.
3. **`S14-carga-prestamos.sql`:** ya no inserta `codigo_libro`; el valor del CSV se usa solo para validar que coincida con `unidad.codigo_libro`. Debe correr antes que las devoluciones.
4. **`S14-carga-devoluciones.sql`:** al final verifica que ninguna unidad quede con más de un préstamo abierto (debe devolver cero filas).
5. **`S14-limpiar-datos.sql`:** ya no menciona la tabla `creado_por` y vacía también `editorial`, `genero`, `autor` y `libro_autor`.
6. **`S14-carga-lectores.sql` y `S14-carga-bibliotecarios.sql`:** sin cambios.
7. **Hito 4:** el trigger de ejemplo «marcar el préstamo como en mora» ya no es necesario (la mora se calcula). Siguen siendo reglas con propósito real: impedir un préstamo sobre una unidad que ya tiene uno abierto (§4.1), impedir un préstamo si el lector tiene uno en mora (`v_prestamo_en_mora`), limitar a 3 préstamos activos por lector, y el procedimiento que registra una devolución.

### 7. Consultas de evidencia

Deben devolver cero filas sobre datos válidos.

```sql
-- 1. Unidades cuyo libro codificado no coincide con codigo_libro (garantizado por CHECK)
SELECT codigo_unit FROM biblioteca.unidad
WHERE split_part(codigo_unit, '-', 2)::int <> codigo_libro;

-- 2. Unidades con más de un préstamo abierto
--    (se verifica tras cargar las devoluciones; lo hará cumplir el Hito 4)
SELECT codigo, COUNT(*) FROM biblioteca.prestamo
WHERE fecha_devolucion IS NULL GROUP BY codigo HAVING COUNT(*) > 1;

-- 3. Libros sin autor registrado
SELECT l.codigo FROM biblioteca.libro l
LEFT JOIN biblioteca.libro_autor la ON la.codigo_libro = l.codigo
WHERE la.codigo_libro IS NULL;

-- 4. Mora calculada (reporte de morosos)
SELECT DISTINCT id_lector FROM biblioteca.v_prestamo_en_mora;
```

### 8. Observaciones fuera del alcance de la normalización (pendientes de aplicar para proximas entregas del proyecto)

- La definición (§3.1) pide baja/inactivación de libros, lectores y cuentas, pero el esquema no tiene indicadores de actividad (por ejemplo `activo boolean`). Conviene agregarlos antes del Hito 5.
- Nada obliga a que la cuenta de un `lector` tenga `perfil = 'lector'` (ni la de un `bibliotecario`, `perfil = 'bibliotecario'`). Puede reforzarse con un trigger o una clave compuesta.
- Los scripts de carga de lectores y bibliotecarios guardan la contraseña inicial `123456` en texto plano en `login_contrasena`. Es provisional: la definición (§6.2) exige hash (por ejemplo bcrypt) y debe resolverse antes del Hito 5.
- Las tablas de entrada `stg_*` de `02_staging.sql` no se modificaron: son tablas de paso en texto y no forman parte del modelo normalizado.

## Lógica en la base de datos

Esta sección lista **todo lo que la base de datos ejecuta por sí sola** (funciones, triggers y vistas), para que ninguna regla quede «invisible» en el código. Quien consulte la base o llame a la API (M7) puede ver aquí qué reglas se aplican y con qué error responden.

Todos los objetos viven en el esquema `biblioteca`. Los triggers y sus funciones están en `programacion.sql` (que reúne `03_trigger_mora.sql` y `04_trigger_validar_prestamo.sql`).

### Objetos

| Objeto | Tipo | Tabla y evento (triggers) | Regla que implementa | Script |
|---|---|---|---|---|
| `plazo_prestamo_dias()` | Función SQL (`IMMUTABLE`) | — | Plazo de préstamo: **14 días** (definición §3.2). Lo leen las vistas `v_prestamo_en_mora` y `v_unidad`. Cambiar el plazo es cambiar solo esta función (B9). | `01_esquema.sql` |
| `limite_prestamos_activos()` | Función SQL (`IMMUTABLE`) | — | Máximo de préstamos activos por lector: **3** (definición §3.2). Lo lee `validar_prestamo()` (B9). | `programacion.sql` |
| `bloquear_prestamo_moroso()` | Función de trigger (PL/pgSQL) | La ejecuta `trg_bloquear_prestamo_moroso` | Consulta `v_prestamo_en_mora` y, si el lector tiene mora, lanza el error con los días de mora. | `programacion.sql` |
| `trg_bloquear_prestamo_moroso` | **Trigger** | `prestamo` · `BEFORE INSERT` · por fila | **B2:** un lector con al menos un préstamo en mora no puede pedir otro hasta ponerse al día. | `programacion.sql` |
| `validar_prestamo()` | Función de trigger (PL/pgSQL) | La ejecuta `trg_validar_prestamo` | Evalúa A1, B1, B2 y B5, con un código de error distinto por regla. Bloquea la fila de la unidad y del lector (`FOR UPDATE`) para evitar condiciones de carrera. | `programacion.sql` |
| `trg_validar_prestamo` | **Trigger** | `prestamo` · `BEFORE INSERT OR UPDATE OF fecha_prestamo, fecha_devolucion, id_lector, codigo` · por fila | **A1:** una unidad solo puede tener un préstamo abierto. **B1:** máximo 3 préstamos activos por lector. **B2:** sin mora para pedir. **B5:** sin fechas futuras de préstamo ni de devolución. | `programacion.sql` |
| `v_prestamo_en_mora` | Vista | Lee `prestamo` | Préstamos abiertos cuyo plazo ya venció, con sus días de mora. Es la base de la regla B2 y de los reportes de mora. La mora **se calcula, no se almacena**. | `01_esquema.sql` |
| `v_unidad` | Vista | Lee `unidad` y `prestamo` | Disponibilidad y estado de mora de cada unidad, derivados de los préstamos abiertos (reemplazan columnas que antes se almacenaban). | `01_esquema.sql` |

### Procedimientos

Todavía **no hay procedimientos creados**. Los propuestos para el Hito 4 y que la API llamará en M7 son:

| Objeto | Tipo | Regla que implementaría | Estado |
|---|---|---|---|
| `registrar_prestamo(documento, codigo_unit)` | Procedimiento | **B3:** registrar un préstamo con `fecha_prestamo = CURRENT_DATE`; el `INSERT` dispara `trg_validar_prestamo`. | Pendiente |
| `registrar_devolucion(id_prestamo)` | Procedimiento | **B4:** registrar la devolución y devolver los días de mora, si los hubo. | Pendiente |

Cuando se creen, se agregan a la tabla de objetos de arriba.

### Códigos de error de los triggers

Para que la API los traduzca a respuestas claras, cada regla responde con un código (`SQLSTATE`) propio:

| Código | Regla | Cuándo se lanza |
|---|---|---|
| `BP001` | A1 | La unidad ya tiene un préstamo abierto. |
| `BP002` | B1 | El lector ya tiene 3 préstamos activos. |
| `BP003` | B2 | El lector tiene un préstamo en mora (lo lanza `trg_validar_prestamo`). |
| `BP004` | B5 | Fecha de préstamo o de devolución futura. |
| `P0001` | B2 | El lector tiene un préstamo en mora (lo lanza `trg_bloquear_prestamo_moroso`, con el código por defecto de `RAISE EXCEPTION`). |

### Cosas que conviene saber

- **B2 está en dos triggers.** Ambos son `BEFORE INSERT`; el de mora se dispara primero (orden alfabético), así que en un `INSERT` con mora responde `P0001` y no `BP003`. Si el equipo deja solo uno, basta con `DROP TRIGGER trg_bloquear_prestamo_moroso ON biblioteca.prestamo;`.
- **Carga masiva.** Los triggers se crean **después** de las cargas, porque `prestamo.csv` inserta todos los préstamos como abiertos y la carga histórica sería rechazada. Para cargas posteriores hay que desactivarlos dentro de la transacción de la carga (`ALTER TABLE biblioteca.prestamo DISABLE TRIGGER ...` y luego `ENABLE TRIGGER ...`; requiere ser dueño de la tabla). No usar `SET session_replication_role = replica`: también apaga las claves foráneas.
- **Cómo ver los triggers de una tabla:** en `psql`, `\dS prestamo` los lista; con `\d+` también se ven los comentarios (`COMMENT ON TRIGGER`) de cada uno.
- **Orden de ejecución:** `01_esquema.sql` → `02_staging.sql` → cargas `S14-*` → `programacion.sql`.
- **Pruebas:** `pruebas_programacion.sql` ejecuta casos que pasan y casos que fallan para cada trigger, compara el resultado esperado con el obtenido y no deja datos modificados.
- **Lo que no es lógica de la base:** los reportes de `reportes.sql` son consultas SQL, no objetos de la base de datos.

## Pendientes que requieren trigger o function

750006C Bases de Datos · Sistema de gestión de biblioteca · Esquema `biblioteca` (normalizado)

Este documento reúne dos listas:

- **Parte A:** pendientes de la normalización (Hito 3) que el esquema por sí solo no puede garantizar y que, para quedar completos, necesitan un trigger o una function.
- **Parte B:** reglas de negocio de la definición del proyecto (`definicion-proyecto-final.md`) que necesitan un trigger o una function para implementarse.

La Parte C recoge lo que **no** necesita trigger (para no confundirlo) y la Parte D, las decisiones de diseño que afectan a todos los triggers (en especial su interacción con la carga masiva).

Leyenda de mecanismos: **TR** = trigger (con su evento), **CT** = constraint trigger diferido (se comprueba al `COMMIT`), **FN** = function, **PR** = procedure (`CALL`).

### Parte A. Normalizaciones pendientes

Estas reglas existían de forma implícita en el modelo anterior y quedaron sin garantía en el esquema normalizado (ver la sección [Normalización](#normalización)).

| ID | Pendiente | Origen en la normalización | Mecanismo | Qué debe validar |
|---|---|---|---|---|
| **A1** | Un solo préstamo abierto por unidad | §4.1. Al eliminar `unidad.disponibilidad` (dato derivado, R-DER) se perdió la garantía de no prestar dos veces la misma unidad. El índice único parcial no es viable porque `prestamo.csv` no trae `fecha_devolucion` y el índice rechazaría los préstamos históricos durante la carga | **TR** `BEFORE INSERT OR UPDATE OF codigo, fecha_devolucion` en `prestamo` | Si `NEW.fecha_devolucion IS NULL`, no debe existir otro préstamo abierto de `NEW.codigo` (excluyendo la propia fila). Debe bloquear la unidad (`SELECT ... FOR UPDATE` sobre `unidad`) para evitar condiciones de carrera |
| **A2** | Todo libro tiene al menos un autor | §3.6 y §4.4. Al extraer `autor` y crear `libro_autor` la participación obligatoria libro → autor ya no la impone una columna `NOT NULL`; una FK no puede exigir «al menos una fila» | **CT** `DEFERRABLE INITIALLY DEFERRED`: `AFTER INSERT` en `libro`; `AFTER DELETE OR UPDATE` en `libro_autor` | Al `COMMIT`, cada libro afectado tiene ≥ 1 fila en `libro_autor`. Debe ser diferido para que `libro` y `libro_autor` se inserten en la misma transacción (como hace la carga). La consulta 3 del §7 de la sección [Normalización](#normalización) lo verifica a posteriori |
| **A3** | La cuenta es de un solo perfil y ese perfil coincide con su tabla hija | §3.1–3.3 (`cuenta_usuario` es padre de `lector` y `bibliotecario`). Nada impide que `lector.id_cuenta` apunte a una cuenta con `perfil = 'bibliotecario'`, ni que una cuenta de perfil `lector` no tenga fila en `lector` | **TR** `BEFORE INSERT OR UPDATE OF id_cuenta` en `lector` y en `bibliotecario`; **CT** diferido en `cuenta_usuario` | (a) `lector.id_cuenta` referencia una cuenta de perfil `lector`; `bibliotecario.id_cuenta`, una de perfil `bibliotecario`. (b) Toda cuenta de perfil `lector` o `bibliotecario` tiene su fila hija al `COMMIT` (diferido: la carga inserta cuenta y fila en la misma transacción). (c) No se puede cambiar `perfil` si la cuenta ya tiene fila hija |


### Parte B. Reglas de negocio que requieren trigger o function

Las reglas con fuente §3.2 son valores por defecto editables por el equipo (siempre que se documenten y justifiquen); por eso se recomienda leer sus parámetros desde functions (ver **B9**) en lugar de escribirlos fijos en cada trigger.

| ID | Regla de negocio | Fuente | Mecanismo | Qué debe validar / hacer |
|---|---|---|---|---|
| **B1** | Un lector tiene como máximo **3 préstamos activos** simultáneos | §3.2 | **TR** `BEFORE INSERT` en `prestamo` | Cuenta los préstamos abiertos del lector; si ya son ≥ límite, lanza excepción. Bloquea la fila del lector (`FOR UPDATE`) para que dos préstamos simultáneos no superen el límite |
| **B2** | Un lector con **al menos un préstamo en mora no puede pedir nuevos préstamos** hasta ponerse al día | §3.2 y ejemplo del Hito 4 | **TR** `BEFORE INSERT` en `prestamo` (misma función que B1 y A1) | Si el lector tiene filas en `v_prestamo_en_mora`, lanza excepción indicando los días de mora. Mora = abierto y `fecha_prestamo + plazo < CURRENT_DATE` |
| **B3** | **Registrar un préstamo** respetando las reglas de §3.2 | §3.1 (4) y §3.2 | **PR** `registrar_prestamo(documento bigint, codigo_unit varchar)` | Verifica que lector y unidad existan, fija `fecha_prestamo = CURRENT_DATE`, toma `id_empleado` del bibliotecario autenticado (§3.2: lo registra el bibliotecario) y hace el `INSERT`, que dispara A1, B1 y B2. Devuelve el `id_prestamo` y la fecha esperada de devolución |
| **B4** | **Registrar una devolución** completa con sus efectos | §3.1 (5) y Hito 4 | **PR** `registrar_devolucion(id_prestamo integer)` | Verifica que el préstamo exista y esté abierto, fija `fecha_devolucion = CURRENT_DATE` y devuelve si hubo mora (`dias_mora`). Con el esquema normalizado, «actualizar disponibilidad y estado de mora» ocurre solo: ambos se derivan de `fecha_devolucion` (vista `v_unidad`) |
| **B5** | No se aceptan **fechas futuras** en préstamos ni devoluciones | Implícita en §3.2; ya aplicada por `S14-carga-devoluciones.sql` | **TR** `BEFORE INSERT OR UPDATE` en `prestamo` | `fecha_prestamo <= CURRENT_DATE` y `fecha_devolucion <= CURRENT_DATE`. No puede ser un `CHECK`: `CURRENT_DATE` no es inmutable y un CHECK con ella se rompe al restaurar o recargar datos históricos. (El CHECK `fecha_devolucion >= fecha_prestamo` ya existe) |
| **B6** | **Baja/inactivación** de libros, lectores y cuentas sin perder el historial | §3.1 (1, 2, 3) | **TR** `BEFORE UPDATE OF activo` en `libro`, `unidad`, `lector`, `cuenta_usuario` | No se desactiva un libro/unidad con préstamo abierto ni un lector con préstamos abiertos; al desactivar un lector o bibliotecario se desactiva su cuenta. **Prerrequisito:** el esquema todavía no tiene columnas `activo` (ver la sección [Normalización](#normalización) §8) |
| **B7** | **Quién crea qué cuenta** | §3.1 (3) y §4 | **TR** `BEFORE INSERT OR UPDATE OF creado_por, perfil` en `cuenta_usuario` (es también A4) | Cuenta de perfil `lector` ⇒ creador de perfil `bibliotecario`; cuenta `bibliotecario` o `auditor` ⇒ creador `administrador`; `administrador` ⇒ solo cuentas semilla (`creado_por` NULL). `creado_por` NULL solo se admite en datos semilla; las cargas masivas deben informar la cuenta que las ejecuta |
| **B8** | **Contraseñas con hash**, nunca en texto plano | §6.2 y Hito 5 | **Opción 1 (API):** bcrypt en Node.js + `CHECK` de formato. **Opción 2 (BD):** **TR** `BEFORE INSERT OR UPDATE OF login_contrasena` con `pgcrypto` (`crypt(..., gen_salt('bf'))`) y **FN** `verificar_login(login, contrasena)` | Si se elige la BD: el trigger aplica el hash si el valor no tiene ya formato bcrypt, y la function compara con `crypt()`. Si se elige la API, no hay trigger. En ambos casos las cargas de lectores y bibliotecarios deben dejar de insertar `'123456'` en texto plano |
| **B9** | **Parámetros editables** de las reglas por defecto (plazo y límite) | §3.2 (reglas ajustables por el equipo) | **FN** `plazo_prestamo_dias()` (ya existe, devuelve 14) y **FN** `limite_prestamos_activos()` (por crear, devuelve 3) | Los triggers B1/B2 y las vistas leen estos valores de las functions: cambiar una regla es cambiar una sola function. Alternativa: tabla `configuracion` leída por las functions |
| **B10** | **Reportes** como functions, para dar a cada rol solo `EXECUTE` | §3.1 (6) y §6.2 | **FN** (opcional): `reporte_libros_mas_prestados(n integer)`, `reporte_lectores_que_mas_leen()`, `reporte_morosos()`, `reporte_notificaciones_mora()` | Las consultas ya existen como SQL. Envolverlas en functions `SECURITY DEFINER` permite que el rol Auditor ejecute los reportes sin recibir `SELECT` directo sobre las tablas (mínimo privilegio). Ni triggers ni functions son obligatorios aquí: la alternativa es otorgar `SELECT` sobre vistas |

### Parte C. Reglas que NO necesitan trigger ni function

Se listan para evitar implementarlas de más.

| Regla | Fuente | Cómo se resuelve |
|---|---|---|
| Un préstamo está **en mora** cuando venció el plazo y no se devolvió | §3.2 | Vista `v_prestamo_en_mora`. Un trigger no puede marcar la mora «al vencer el plazo» (ejemplo del Hito 4), porque el paso del tiempo no es un evento de la base de datos; mantenerla almacenada exigiría un proceso programado. Por eso se calcula (ver la sección [Normalización](#normalización) §5) |
| **Disponibilidad** de una unidad | §3.1 (5) | Vista `v_unidad` (calculada). La regla «disponible no puede estar en mora» se cumple por construcción |
| `codigo_unit` coherente con `codigo_libro` | §4.2 de la normalización | `CHECK` `unidad_libro_coincide` (ya existe) |
| `libro.codigo` coherente con `libro.isbn` (últimos 9 dígitos) | §3.5 de la normalización | `CHECK (codigo = right(isbn, 9)::integer)`: es una expresión inmutable sobre la misma fila; no requiere trigger |
| Fecha de devolución no anterior al préstamo | §3.2 | `CHECK` `prestamo_fechas_ok` (ya existe) |
| El lector «consulta su propio historial» pero no ve datos de otros | §4 | Políticas de seguridad por fila (RLS) o vistas filtradas por usuario; es del Hito 5, no un trigger |
| Auditor solo lectura; Administrador no opera libros ni préstamos; Bibliotecario no ve reportes agregados | §4 y §6.2 | `GRANT` / `REVOKE` sobre cuatro roles de PostgreSQL (Hito 5) |
| El lector no se autogestiona el préstamo | §3.2 | Privilegios del rol Lector (sin `INSERT` en `prestamo`); no hace falta validarlo en un trigger |
| Validación de filas mal formadas y duplicados en la carga CSV | §5 | Scripts `S14-carga-*.sql` (staging + reglas de rechazo) |

### Parte D. Decisiones de diseño comunes a todos los triggers

1. **Una sola función de validación de préstamos.** A1, B1, B2 y B5 se evalúan sobre el mismo evento (`INSERT` en `prestamo`); conviene implementarlos en una función `validar_prestamo()` con un solo trigger `BEFORE INSERT OR UPDATE`, y mensajes de error distintos por regla.
2. **Interacción con la carga masiva (crítico).** `prestamo.csv` inserta todos los préstamos como abiertos y `devoluciones.csv` los cierra después; con los triggers A1, B1 y B2 activos, la carga histórica sería rechazada (más de 3 préstamos abiertos por lector, misma unidad abierta varias veces, mora). Por eso:
   - Los triggers se crean en un script posterior a la carga (por ejemplo `03_reglas.sql`) y se nombran explícitamente (por ejemplo `trg_validar_prestamo`).
   - Las cargas masivas posteriores deben desactivarlos dentro de su transacción: `ALTER TABLE prestamo DISABLE TRIGGER trg_validar_prestamo;` … `ENABLE TRIGGER`. Requiere ser dueño de la tabla.
   - **No** usar `SET session_replication_role = replica` para esto: además de los triggers de usuario apaga las claves foráneas (se comprobó que acepta una fila con FK violada) y la carga dejaría de validar integridad referencial.
   - Alternativa más segura frente a abusos: que el trigger consulte un parámetro de sesión (`current_setting('biblioteca.carga_masiva', true)`) que solo el rol dueño pueda modificar; con una variable de sesión común, cualquier rol podría activarla.
3. **Concurrencia.** B1 y A1 comparan contra el estado actual: sin bloqueo, dos transacciones simultáneas pueden superar el límite o prestar la misma unidad. Bloquear la fila de `lector` (B1) y de `unidad` (A1) con `SELECT ... FOR UPDATE` dentro del trigger.
4. **Triggers diferidos para participación obligatoria.** A2 y A3(b) deben ser `CONSTRAINT TRIGGER ... DEFERRABLE INITIALLY DEFERRED`, porque las cargas insertan padre e hijo en la misma transacción y la regla solo es verdadera al final.
5. **Privilegios.** Las functions que escriben datos (`registrar_prestamo`, `registrar_devolucion`) se ejecutan con el rol Bibliotecario; si usan `SECURITY DEFINER`, fijar `SET search_path` en la function para evitar suplantación de objetos.
6. **Mensajes de error.** Usar `RAISE EXCEPTION` con un `ERRCODE` propio por regla (por ejemplo `P0001`…) para que la API pueda traducirlos a respuestas HTTP claras.

### Propuesta para el Hito 4

La definición exige al menos un procedimiento y un trigger con propósito real de negocio, y una demo del disparo con datos reales del proyecto.

| Entregable | Elemento propuesto | Reglas que cubre |
|---|---|---|
| Trigger | `trg_validar_prestamo` (`BEFORE INSERT OR UPDATE` en `prestamo`) | A1, B1, B2, B5 |
| Procedimiento | `registrar_devolucion` | B4 |
| Procedimiento adicional (opcional) | `registrar_prestamo` | B3 |
| Demo | Intentar un 4.º préstamo, un préstamo a un lector moroso y un préstamo de una unidad ya prestada; mostrar el error de cada uno y luego una devolución exitosa | — |