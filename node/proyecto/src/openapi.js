import path from 'node:path';
import { fileURLToPath } from 'node:url';
import swaggerJsdoc from 'swagger-jsdoc';

// Lee los comentarios @openapi de todo src/. La ruta se calcula desde este archivo,
// así que no depende del directorio desde el que se ejecute node.
const carpetaSrc = path.dirname(fileURLToPath(import.meta.url));

// Una única especificación OpenAPI para /docs y /openapi.json.
// Reglas para los comentarios @openapi de las rutas:
//   - Toda operación exige token Bearer por defecto.
//   - POST /login debe llevar "security: []" para quedar sin autenticación.
//   - Las respuestas de error usan el esquema Error de abajo.
export const especificacionOpenApi = swaggerJsdoc({
  definition: {
    openapi: '3.0.3',
    info: {
      title: 'API REST — Sistema de Biblioteca (Hito 5)',
      version: '1.0.0',
      description:
        'API con control de acceso basado en roles de PostgreSQL, bcrypt y consultas parametrizadas. ' +
        'Todas las operaciones requieren token Bearer, salvo POST /login.',
    },
    servers: [{ url: 'http://localhost:3000', description: 'Entorno Docker local' }],
    tags: [
      { name: 'Autenticación' },
      { name: 'Libros' },
      { name: 'Lectores' },
      { name: 'Préstamos' },
      { name: 'Devoluciones' },
      { name: 'Cuentas' },
      { name: 'Reportes' },
    ],
    security: [{ bearerAuth: [] }],
    components: {
      securitySchemes: {
        bearerAuth: {
          type: 'http',
          scheme: 'bearer',
          bearerFormat: 'token',
        },
      },
      schemas: {
        Error: {
          type: 'object',
          required: ['error'],
          properties: {
            error: {
              type: 'string',
              example: 'La unidad U-001-1 ya tiene un préstamo abierto.',
            },
            codigo: {
              type: 'string',
              example: 'BP001',
              description: 'SQLSTATE de PostgreSQL cuando el error viene de la base de datos.',
            },
          },
        },
      },
    },
  },
  apis: [path.join(carpetaSrc, '**', '*.js')],
});
