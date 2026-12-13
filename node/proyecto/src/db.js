import pg from 'pg';

// Lee una variable obligatoria del entorno. No hay valores por defecto para usuarios
// ni contraseñas: si falta una, el arranque se detiene con un mensaje claro.
function requerir(nombre) {
  const valor = process.env[nombre];
  if (!valor) {
    throw new Error(`Falta la variable de entorno ${nombre} (ver .env.example)`);
  }
  return valor;
}

// Datos comunes de conexión. El usuario y la contraseña son propios de cada pool.
const conexion = {
  host: process.env.DB_HOST ?? 'localhost',
  port: Number(process.env.DB_PORT ?? 5432),
  database: process.env.DB_NAME ?? 'curso',
};

// Usuario esperado de cada pool, para comprobar al arrancar que entró con el rol correcto.
const usuarioEsperado = {};

// Un pool por rol: cada perfil de la API se conecta con su propio rol de PostgreSQL.
function crearPool(perfil, varUsuario, varContrasena) {
  const user = requerir(varUsuario);
  usuarioEsperado[perfil] = user;

  const pool = new pg.Pool({
    ...conexion,
    user,
    password: requerir(varContrasena),
    options: '-c search_path=biblioteca',
  });
  // Un error en una conexión ociosa no debe tumbar el proceso.
  pool.on('error', (err) => {
    console.error(`Error en el pool "${perfil}":`, err.message);
  });
  return pool;
}

export const pools = {
  api_login: crearPool('api_login', 'DB_USER_LOGIN', 'DB_PASS_LOGIN'),
  lector: crearPool('lector', 'DB_USER_LECTOR', 'DB_PASS_LECTOR'),
  bibliotecario: crearPool('bibliotecario', 'DB_USER_BIBLIO', 'DB_PASS_BIBLIO'),
  administrador: crearPool('administrador', 'DB_USER_ADMIN', 'DB_PASS_ADMIN'),
  auditor: crearPool('auditor', 'DB_USER_AUDITOR', 'DB_PASS_AUDITOR'),
};

// Al arrancar: cada pool debe entrar con su rol esperado y ninguno debe ser superusuario.
export async function verificarPoolsSinSuperusuario() {
  for (const [perfil, pool] of Object.entries(pools)) {
    const { rows } = await pool.query(
      'SELECT current_user AS rol, usesuper FROM pg_user WHERE usename = current_user'
    );
    const { rol, usesuper } = rows[0];

    if (usesuper) {
      throw new Error(`PELIGRO: el pool "${perfil}" está conectado como superusuario (${rol})`);
    }
    if (rol !== usuarioEsperado[perfil]) {
      throw new Error(`El pool "${perfil}" entró como "${rol}", se esperaba "${usuarioEsperado[perfil]}"`);
    }
    console.log(`✔ Pool ${perfil.padEnd(14)} -> rol:${rol} (superusuario: no)`);
  }
}
