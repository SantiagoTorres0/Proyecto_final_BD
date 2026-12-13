// dotenv debe ser el primer import: los pools leen DB_* al cargarse el módulo db.js.
import 'dotenv/config';
import { app } from './app.js';
import { pools, verificarPoolsSinSuperusuario } from './db.js';

const PUERTO = Number(process.env.PORT ?? 3000);

// No se escucha si algún pool no entra con su rol o tiene privilegios de superusuario.
try {
  await verificarPoolsSinSuperusuario();
} catch (err) {
  console.error(`No se puede arrancar la API: ${err.message}`);
  process.exit(1);
}

const servidor = app.listen(PUERTO, () => {
  console.log(`API en http://localhost:${PUERTO} · documentación en http://localhost:${PUERTO}/docs`);
});

// Al detener el proceso: primero se dejan de aceptar peticiones y después se cierran los pools.
async function apagar() {
  servidor.close();
  await Promise.all(Object.values(pools).map((pool) => pool.end()));
  process.exit(0);
}
process.on('SIGINT', apagar);
process.on('SIGTERM', apagar);
