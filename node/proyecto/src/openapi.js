import swaggerJsdoc from 'swagger-jsdoc';

// Construye una única especificación OpenAPI a partir de los comentarios @openapi.
export const especificacionOpenApi = swaggerJsdoc({
  definition: {
    openapi: '3.0.3',
    info: {
      title: 'API REST — Sistema de Biblioteca (Hito 5)',
      version: '1.0.0',
      description: 'API con control de acceso basado en roles de PostgreSQL, bcrypt y consultas parametrizadas.',
    },
    components: {
      securitySchemes: {
        bearerAuth: {
          type: 'http',
          scheme: 'bearer',
        },
      },
    },
  },
  apis: ['./src/auth.js', './src/rutas/*.js'],
});
