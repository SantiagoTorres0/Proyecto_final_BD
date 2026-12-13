import path from 'node:path';
import { fileURLToPath } from 'node:url';
import express from 'express';
import { apiReference } from '@scalar/express-api-reference';
import { rutasAuth } from './auth.js';
import { rutasLibros } from './rutas/libros.js';
import { rutasLectores } from './rutas/lectores.js';
import { rutasPrestamos } from './rutas/prestamos.js';
import { rutasReportes } from './rutas/reportes.js';
import { rutasCuentas } from './rutas/cuentas.js';
import { especificacionOpenApi } from './openapi.js';
import { manejarErrores } from './errores.js';

// public/ está junto a src/, sin depender del directorio desde el que se ejecute node.
const carpetaPublica = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', 'public');

export const app = express();

app.use(express.json({ limit: '100kb' }));
app.use(express.static(carpetaPublica));

// Especificación OpenAPI y consola interactiva de Scalar.
app.get('/openapi.json', (_req, res) => res.json(especificacionOpenApi));
app.use('/docs', apiReference({ spec: { url: '/openapi.json' } }));

app.use(rutasAuth);
app.use(rutasLibros);
app.use(rutasLectores);
app.use(rutasPrestamos);
app.use(rutasReportes);
app.use(rutasCuentas);

// Ruta inexistente: respuesta JSON, igual que el resto de la API.
app.use((_req, res) => res.status(404).json({ error: 'Ruta no encontrada' }));

// Debe ir al final: convierte errores de PostgreSQL y de Express en respuestas HTTP.
app.use(manejarErrores);
