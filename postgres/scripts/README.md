# `postgres/scripts/`

Scripts SQL sueltos que **no se ejecutan automáticamente** — quedan
disponibles dentro del contenedor en `/scripts` para correrlos a mano,
cuantas veces se quiera, sin perder los datos existentes. Útil para
consultas de una práctica, un `ALTER TABLE`, o probar algo sin tocar el
esquema inicial.

```bash
docker compose exec postgres psql -U curso -d curso -f /scripts/mi_consulta.sql
```

O entrar a una sesión interactiva de `psql` y ejecutar el `\i` desde ahí:

```bash
docker compose exec postgres psql -U curso -d curso
curso=# \i /scripts/mi_consulta.sql
```

## Roles de la aplicación (Hito 5)

`roles.sql` crea los roles `biblioteca_lector`, `biblioteca_bibliotecario`,
`biblioteca_administrador`, `biblioteca_auditor` y `biblioteca_api_login`.
No son superusuarios y no heredan privilegios. El script también crea las
vistas de catálogo/reportes y las funciones `SECURITY DEFINER` necesarias para
consultar el historial, resolver el login y administrar cuentas de
bibliotecario/lector sin exponer los hashes. Las funciones se ejecutan como
`biblioteca_fn_owner`, un rol interno `NOLOGIN`/`NOSUPERUSER` con permisos de
tabla acotados, no como el superusuario que instala el esquema.

En una base ya inicializada, ejecuta el script y la batería de permisos:

```bash
docker compose exec postgres psql -U curso -d curso -f /scripts/roles.sql
docker compose exec postgres psql -U curso -d curso -f /scripts/pruebas-permisos.sql
```

En una base nueva, `postgres/init/03_roles.sql` ejecuta automáticamente el
mismo `roles.sql` después del esquema y las tablas de staging. Los roles deben
conectarse a `biblioteca` con los nombres de usuario anteriores; sus
contraseñas de desarrollo (`lector_dev`, `bibliotecario_dev`,
`administrador_dev`, `auditor_dev`, `api_login_dev`) no se deben usar fuera de
un entorno local.

La aplicación debe autenticar con `biblioteca_api_login` mediante
`biblioteca.auth_info(login)`, comparar `password_hash` con bcrypt y luego
usar el pool del perfil correspondiente. Para el historial, la API debe pasar
el documento de la sesión autenticada a `historial_lector`; nunca debe aceptar
ese documento desde la petición del lector.

Los préstamos se registran y devuelven mediante los procedimientos encapsulados
del Hito 4 y quedan sujetos a los triggers de disponibilidad, mora, cupo y
fechas. Libros y lectores utilizan baja lógica mediante `activo=false`; no se
concede borrado físico.

Las cargas semilla usan `semilla-hash.sql` y deben conservar el hash bcrypt
documentado. No se deben insertar contraseñas conocidas directamente en
`cuenta_usuario`. Una recarga limpia debe volver a producir únicamente hashes
válidos y las cuentas de prueba deben iniciar sesión con la contraseña
documentada.

Después de ejecutar `roles.sql`, ejecuta `pruebas-permisos.sql`. Si falla la
batería o falta alguna función de baja lógica, vuelve a ejecutar el script
completo antes de documentar el Hito 5 como cerrado. El estado abierto y la
lista priorizada están en
`md's/pendientes.md`.
