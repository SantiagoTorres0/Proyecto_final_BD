import { Router } from 'express';
import { requiere } from '../auth.js';

export const rutasLibros = Router();

/**
 * @openapi
 * /libros:
 *   get:
 *     tags: [Libros]
 *     summary: Consultar catálogo de libros
 *     security: [{ bearerAuth: [] }]
 *     parameters:
 *       - in: query
 *         name: q
 *         schema: { type: string }
 *     responses:
 *       200: { description: Lista de libros del catálogo }
 */
rutasLibros.get('/libros', requiere('lector', 'bibliotecario'), async (req, res) => {
  const q = (req.query.q ?? '').trim();
  // Sin búsqueda se usa una consulta simple; con búsqueda se parametrizan los comodines.
  if (!q) {
    const { rows } = await req.db.query('SELECT * FROM biblioteca.catalogo_libros ORDER BY titulo');
    return res.json(rows);
  }
  const { rows } = await req.db.query(
    `SELECT * FROM biblioteca.catalogo_libros
     WHERE titulo ILIKE $1 OR isbn = $2 OR EXISTS (
       SELECT 1 FROM unnest(autores) AS a WHERE a ILIKE $1
     )
     ORDER BY titulo`,
    [`%${q}%`, q]
  );
  res.json(rows);
});

/**
 * @openapi
 * /libros/{codigo}:
 *   get:
 *     tags: [Libros]
 *     summary: Obtener un libro por su código
 *     security: [{ bearerAuth: [] }]
 *     parameters:
 *       - in: path
 *         name: codigo
 *         required: true
 *         schema: { type: integer }
 *     responses:
 *       200: { description: Detalle del libro }
 *       404: { description: Libro no encontrado }
 */
rutasLibros.get('/libros/:codigo', requiere('lector', 'bibliotecario'), async (req, res) => {
  // El código de ruta se pasa como parámetro y nunca se concatena al SQL.
  const { rows } = await req.db.query(
    'SELECT * FROM biblioteca.catalogo_libros WHERE codigo = $1',
    [req.params.codigo]
  );
  if (rows.length === 0) return res.status(404).json({ error: 'Libro no encontrado' });
  res.json(rows[0]);
});

/**
 * @openapi
 * /libros:
 *   post:
 *     tags: [Libros]
 *     summary: Registrar un nuevo libro (solo bibliotecario)
 *     security: [{ bearerAuth: [] }]
 *     requestBody:
 *       required: true
 *       content:
 *         application/json:
 *           schema:
 *             type: object
 *             required: [codigo, isbn, titulo, edicion, id_genero, id_editorial]
 *             properties:
 *               codigo: { type: integer, example: 999 }
 *               isbn: { type: string, example: "9780000000999" }
 *               titulo: { type: string, example: "Pedro Páramo" }
 *               edicion: { type: string, example: "1ra" }
 *               id_genero: { type: integer, example: 1 }
 *               id_editorial: { type: integer, example: 1 }
 *     responses:
 *       201: { description: Libro creado }
 *       409: { description: Código o ISBN duplicado }
 */
rutasLibros.post('/libros', requiere('bibliotecario'), async (req, res) => {
  const { codigo, isbn, titulo, edicion, id_genero, id_editorial } = req.body ?? {};
  // INSERT parametrizado evita inyección y devuelve la fila creada.
  const { rows } = await req.db.query(
    `INSERT INTO biblioteca.libro (codigo, isbn, titulo, edicion, id_genero, id_editorial)
     VALUES ($1, $2, $3, $4, $5, $6)
     RETURNING codigo, isbn, titulo, edicion, id_genero, id_editorial`,
    [codigo, isbn, titulo, edicion, id_genero, id_editorial]
  );
  res.status(201).json(rows[0]);
});

/**
 * @openapi
 * /libros/{codigo}:
 *   put:
 *     tags: [Libros]
 *     summary: Actualizar datos de un libro (solo bibliotecario)
 *     security: [{ bearerAuth: [] }]
 *     parameters:
 *       - in: path
 *         name: codigo
 *         required: true
 *         schema: { type: integer }
 *     requestBody:
 *       required: true
 *       content:
 *         application/json:
 *           schema:
 *             type: object
 *             required: [titulo, edicion, id_genero, id_editorial]
 *             properties:
 *               titulo: { type: string }
 *               edicion: { type: string }
 *               id_genero: { type: integer }
 *               id_editorial: { type: integer }
 *     responses:
 *       200: { description: Libro actualizado }
 *       404: { description: Libro no encontrado }
 */
rutasLibros.put('/libros/:codigo', requiere('bibliotecario'), async (req, res) => {
  const { titulo, edicion, id_genero, id_editorial } = req.body ?? {};
  // UPDATE con RETURNING distingue actualización exitosa de código inexistente.
  const { rows } = await req.db.query(
    `UPDATE biblioteca.libro
     SET titulo = $2, edicion = $3, id_genero = $4, id_editorial = $5
     WHERE codigo = $1
     RETURNING codigo, isbn, titulo, edicion, id_genero, id_editorial`,
    [req.params.codigo, titulo, edicion, id_genero, id_editorial]
  );
  if (rows.length === 0) return res.status(404).json({ error: 'Libro no encontrado' });
  res.json(rows[0]);
});
