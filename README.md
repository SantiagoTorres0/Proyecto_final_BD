# Proyecto final: sistema de biblioteca

Aplicación de biblioteca con PostgreSQL 16, una API REST en Node.js y pgAdmin.
Los servicios se ejecutan con Docker Compose; los datos de PostgreSQL
persisten localmente en `postgres/data/`.

## Requisitos

- Docker Engine con el complemento Docker Compose, o Docker Desktop.
- Git para obtener el repositorio.

Comprueba que Compose esté instalado:

```bash
docker compose version
```

## Preparar el entorno

Desde la raíz del repositorio, crea el archivo de entorno que usa la API:

```bash
cp node/proyecto/.env.example node/proyecto/.env
```

Edita `node/proyecto/.env` y completa las cinco contraseñas de conexión
(`DB_PASS_LOGIN`, `DB_PASS_LECTOR`, `DB_PASS_BIBLIO`, `DB_PASS_ADMIN` y
`DB_PASS_AUDITOR`). Para la configuración local inicial, corresponden a los
roles creados por `postgres/scripts/roles.sql`:

| Variable | Usuario de PostgreSQL | Contraseña local inicial |
|---|---|---|
| `DB_PASS_LOGIN` | `biblioteca_api_login` | `api_login_dev` |
| `DB_PASS_LECTOR` | `biblioteca_lector` | `lector_dev` |
| `DB_PASS_BIBLIO` | `biblioteca_bibliotecario` | `bibliotecario_dev` |
| `DB_PASS_ADMIN` | `biblioteca_administrador` | `administrador_dev` |
| `DB_PASS_AUDITOR` | `biblioteca_auditor` | `auditor_dev` |

Son credenciales exclusivas para desarrollo local; no las uses en producción.
El archivo `.env` no se versiona. En Docker Compose, la API se conecta al
servicio `postgres` aunque `DB_HOST` en el ejemplo diga `localhost`.

## Iniciar los servicios

```bash
docker compose up -d
docker compose ps
```

En un directorio de datos PostgreSQL vacío, la primera inicialización ejecuta
automáticamente, en orden, los scripts de `postgres/init/`:

1. `01_esquema.sql`: crea el esquema `biblioteca` y sus tablas, funciones y
   vistas.
2. `02_staging.sql`: crea las tablas de staging y la bitácora de rechazos para
   cargar CSV.
3. `03_roles.sql`: crea los roles de la API y aplica permisos mediante
   `postgres/scripts/roles.sql`.

Los scripts de inicialización se ejecutan **solo al crear una base de datos
nueva**. No se vuelven a ejecutar con `docker compose restart` ni al apagar y
encender los servicios. Además, `01_esquema.sql` elimina y recrea el esquema
`biblioteca`; no lo ejecutes manualmente sobre una base que quieras conservar.

Servicios disponibles:

| Servicio | Dirección |
|---|---|
| API | <http://localhost:3000> |
| Documentación interactiva de la API | <http://localhost:3000/docs> |
| Especificación OpenAPI | <http://localhost:3000/openapi.json> |
| pgAdmin | <http://localhost:5050> |
| PostgreSQL | `localhost:5432` |

pgAdmin precarga la conexión al servidor `postgres`. En la configuración
inicial, inicia sesión en pgAdmin con `estudiante@curso.edu.co` y contraseña
`curso`; para la conexión precargada usa `curso` como contraseña del usuario
de PostgreSQL. La base de datos también se llama `curso`.

La API verifica al arrancar que puede conectarse con los cinco roles y que
ninguno es superusuario. Si no inicia, revisa que hayas completado las
contraseñas del archivo `.env` y consulta sus logs:

```bash
docker compose logs -f node
```

## Importar los datos semilla

La inicialización crea el esquema, pero **no importa los CSV**. Con los
servicios arriba, ejecuta el cargador que procesa los archivos en el orden
requerido (libros, lectores, bibliotecarios, unidades, préstamos y
devoluciones):

```bash
docker compose exec postgres \
  psql -U curso -d curso -f /scripts/datos-prueba.sql
```

El cargador muestra los registros cargados y rechazados. Con los archivos
incluidos, se esperan 0 rechazos y 32 libros, 20 lectores, 5 bibliotecarios,
64 unidades y 20 préstamos. Para revisar si hubo filas rechazadas:

```bash
docker compose exec postgres \
  psql -U curso -d curso -c \
  "SELECT archivo, linea, motivo FROM biblioteca.rechazo_carga ORDER BY id;"
```

El cargador completo no crea las cuentas de administrador y auditor. Para
agregarlas también, ejecuta:

```bash
docker compose exec postgres \
  psql -U curso -d curso -f /scripts/S14-carga-admin-auditor.sql
```

Las cuentas semilla de la aplicación usan la contraseña de prueba
`biblioteca2026`: los lectores ingresan con su correo; los bibliotecarios, con
`bib001` a `bib005`; y las cuentas adicionales, con `admin` y `auditor`.
Estas son credenciales de demostración, no contraseñas para producción.

## Interfaz gráfica de la biblioteca

Abre <http://localhost:3000> en el navegador. Esta página es la interfaz web
del sistema (no pgAdmin) y se sirve desde la misma API. Inicia sesión con un
usuario semilla y la contraseña `biblioteca2026`. En la pantalla de acceso
hay botones de ejemplo para completar el usuario; todavía debes escribir la
contraseña.

- **Lector:** usa el correo registrado en `lectores_semilla.csv` (por ejemplo,
  `mariana.gomez@correo-ejemplo.edu.co`); puede consultar y filtrar el
  catálogo, además de ver sus préstamos y mora.
- **Bibliotecario:** `bib001` (también `bib002` a `bib005`); puede registrar
  préstamos y devoluciones y gestionar libros, lectores, géneros y editoriales.
- **Administrador:** `admin`; puede crear y gestionar cuentas de
  bibliotecario. Esta cuenta solo está disponible después de ejecutar
  `S14-carga-admin-auditor.sql`.
- **Auditor:** `auditor`; puede consultar los reportes. También requiere
  ejecutar `S14-carga-admin-auditor.sql`.

Al cerrar sesión puedes cambiar de perfil. Las sesiones de la API se guardan
en memoria, así que si reinicias el contenedor Node tendrás que volver a
iniciar sesión.

## Conectarse y probar la API

La API escucha en <http://localhost:3000>. Para ver la documentación
interactiva, abre <http://localhost:3000/docs>; desde ahí puedes consultar las
rutas y enviar solicitudes. El JSON de OpenAPI está en
<http://localhost:3000/openapi.json>. La mayoría de las rutas requieren
autenticación: primero llama a `POST /login` con `usuario` y `contrasena`.
Por ejemplo, desde una terminal:

```bash
curl -X POST http://localhost:3000/login \
  -H 'Content-Type: application/json' \
  -d '{"usuario":"bib001","contrasena":"biblioteca2026"}'
```

La respuesta contiene un `token`. En `/docs`, usa **Authorize** y pega el
token para probar rutas protegidas. Desde `curl`, envíalo como token Bearer
(sustituye `<TOKEN>` por el valor recibido):

```bash
curl http://localhost:3000/libros \
  -H 'Authorization: Bearer <TOKEN>'
```

El endpoint de libros requiere un perfil de lector o bibliotecario. Las demás
rutas están protegidas según el rol y están descritas en `/docs`.

Para volver a cargar todos los datos desde cero, puedes usar:

```bash
docker compose exec postgres \
  psql -U curso -d curso -v reiniciar=1 -f /scripts/datos-prueba.sql
```

**Esto borra los datos cargados en las tablas de la biblioteca antes de
recargarlos.** No borra el esquema. Las cuentas `admin` y `auditor` se cargan
por separado; si quieres incluirlas tras reiniciar, vuelve a ejecutar el
comando de `S14-carga-admin-auditor.sql`.

Los CSV están en `postgres/scripts/datos/`. Los scripts y opciones de carga
individual se describen en [`postgres/scripts/README.md`](postgres/scripts/README.md).

## Conectarse a PostgreSQL y consultar datos

Abrir una consola `psql`:

```bash
docker compose exec postgres psql -U curso -d curso
```

Algunos comandos útiles dentro de `psql`:

```sql
\dt biblioteca.*                         -- tablas
SELECT * FROM biblioteca.catalogo_libros; -- catálogo (disponible tras cargar roles.sql)
SELECT * FROM biblioteca.v_unidad;        -- unidades, disponibilidad y mora
```

También puedes ejecutar un archivo SQL de `postgres/scripts/` sin copiarlo al
contenedor. Por ejemplo:

```bash
docker compose exec postgres \
  psql -U curso -d curso -f /scripts/reportes.sql
```

Para conectarte desde una herramienta en el host, usa `localhost:5432`, base
`curso` y usuario/contraseña `curso` con la configuración predeterminada.
Desde otro contenedor de Compose, el host es `postgres`.

## Comandos frecuentes

```bash
docker compose ps                       # estado de los servicios
docker compose logs -f postgres         # logs de PostgreSQL
docker compose logs -f node              # logs de la API
docker compose logs -f pgadmin           # logs de pgAdmin
docker compose restart node              # reiniciar la API
docker compose down                      # detener los servicios
```

`docker compose down` conserva la base de datos. No borres `postgres/data/` ni
ejecutes `docker compose down -v` salvo que quieras eliminar datos
persistentemente almacenados. Los puertos se pueden cambiar copiando el
`.env.example` de la raíz a `.env` y ajustando `POSTGRES_PORT`, `PGADMIN_PORT` o
`NODE_PORT`; el archivo de la raíz es distinto de `node/proyecto/.env`.

## Estructura relevante

- `postgres/init/`: esquema, staging y configuración inicial de roles.
- `postgres/scripts/`: cargadores, CSV semilla, reportes y scripts SQL
  ejecutables manualmente.
- `node/proyecto/`: API Node.js, configuración local y recursos web.
- `docker-compose.yml`: definición de los servicios PostgreSQL, pgAdmin y
  Node.js.
