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

const servidor = app.listen(PUERTO, (err) => {
  if (err) return fallar(err);
  console.log(`API en http://localhost:${PUERTO} · documentación en http://localhost:${PUERTO}/docs`);
});

// Por si el error llega como evento y no como argumento del callback.
servidor.on('error', fallar);

function fallar(err) {
  const motivo = err.code === 'EADDRINUSE'
    ? `el puerto ${PUERTO} ya está en uso (revisa con: sudo ss -ltnp | grep ${PUERTO})`
    : err.message;
  console.error(`No se pudo arrancar la API: ${motivo}`);
  process.exit(1);
}

// Al detener el proceso: primero se dejan de aceptar peticiones y después se cierran los pools.
async function apagar() {
  servidor.close();
  await Promise.all(Object.values(pools).map((pool) => pool.end()));
  process.exit(0);
}
process.on('SIGINT', apagar);
process.on('SIGTERM', apagar);
