import express from 'express';
// Swagger escalar proporciona la interfaz visual de la documentación OpenAPI.
import { apiReference } from '@scalar/express-api-reference';
// Importa los módulos que encapsulan autenticación y cada grupo de endpoints.
import { rutasAuth } from './auth.js';
import { rutasLibros } from './rutas/libros.js';
import { rutasLectores } from './rutas/lectores.js';
import { rutasPrestamos } from './rutas/prestamos.js';
import { rutasReportes } from './rutas/reportes.js';
import { rutasCuentas } from './rutas/cuentas.js';
import { especificacionOpenApi } from './openapi.js';
import { manejarErrores } from './errores.js';

// Crea la aplicación Express compartida por desarrollo y pruebas.
export const app = express();

// Permite leer JSON y archivos públicos enviados por el cliente.
app.use(express.json());
app.use(express.static('public'));

// Expone el documento OpenAPI y monta la consola interactiva de Scalar.
app.get('/openapi.json', (_req, res) => res.json(especificacionOpenApi));
app.use('/docs', apiReference({ spec: { url: '/openapi.json' } }));

// Registra autenticación y las rutas REST en el orden de la aplicación.
app.use(rutasAuth);
app.use(rutasLibros);
app.use(rutasLectores);
app.use(rutasPrestamos);
app.use(rutasReportes);
app.use(rutasCuentas);

// Debe ser el último middleware para convertir errores SQL en respuestas HTTP.
app.use(manejarErrores);
