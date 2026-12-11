import { app } from './app.js';
import { verificarPoolsSinSuperusuario } from './db.js';

// Permite configurar el puerto mediante una variable de entorno.
const PUERTO = process.env.PORT ?? 3000;

// Cancela el arranque si algún pool está conectado con privilegios de superusuario.
await verificarPoolsSinSuperusuario();
app.listen(PUERTO, () => {
  console.log(`API en http://localhost:${PUERTO} · documentación en http://localhost:${PUERTO}/docs`);
});
