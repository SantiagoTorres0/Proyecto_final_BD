import pg from 'pg';

// Fabrica un pool exclusivo por rol para mantener la autorización de PostgreSQL.
function crearPool(user, password) {
  return new pg.Pool({
    user,
    password,
    options: '-c search_path=biblioteca',
  });
}

export const pools = {
  api_login:     crearPool(process.env.DB_USER_LOGIN     ?? 'biblioteca_api_login',     process.env.DB_PASS_LOGIN     ?? 'api_login_dev'),
  lector:        crearPool(process.env.DB_USER_LECTOR    ?? 'biblioteca_lector',        process.env.DB_PASS_LECTOR    ?? 'lector_dev'),
  bibliotecario: crearPool(process.env.DB_USER_BIBLIO    ?? 'biblioteca_bibliotecario', process.env.DB_PASS_BIBLIO    ?? 'bibliotecario_dev'),
  administrador: crearPool(process.env.DB_USER_ADMIN     ?? 'biblioteca_administrador', process.env.DB_PASS_ADMIN     ?? 'administrador_dev'),
  auditor:       crearPool(process.env.DB_USER_AUDITOR   ?? 'biblioteca_auditor',       process.env.DB_PASS_AUDITOR   ?? 'auditor_dev'),
};

export async function verificarPoolsSinSuperusuario() {
  for (const [perfil, pool] of Object.entries(pools)) {
    // Comprueba el rol real del servidor antes de aceptar conexiones API.
    const { rows } = await pool.query(
      'SELECT current_user AS rol, usesuper FROM pg_user WHERE usename = current_user'
    );
    if (rows[0]?.usesuper) {
      throw new Error(`PELIGRO: el pool "${perfil}" está conectado como superusuario (${rows[0].rol})`);
    }
    console.log(`✔ Pool ${perfil.padEnd(14)} -> rol:${rows[0].rol} (superusuario: no)`);
  }
}
