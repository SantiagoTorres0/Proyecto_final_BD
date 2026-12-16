import { Router } from 'express';
import { requiere } from '../auth.js';

export const rutasLibros = Router();

const texto = (v) => typeof v === 'string' && v.trim() !== '';
// Escapa los comodines de LIKE para que la búsqueda del usuario se trate como texto literal.
const escaparLike = (s) => s.replace(/[\\%_]/g, '\\$&');

/**
 * @openapi
 * /libros:
 *   get:
 *     tags: [Libros]
 *     summary: Consultar catálogo de libros activos
 *     security: [{ bearerAuth: [] }]
 *     parameters:
 *       - in: query
 *         name: q
 *         schema: { type: string }
 *         description: Texto a buscar en título, autores o ISBN exacto
 *     responses:
 *       200: { description: "Lista de libros del catálogo" }
 */
rutasLibros.get('/libros', requiere('lector', 'bibliotecario'), async (req, res) => {
  const q = typeof req.query.q === 'string' ? req.query.q.trim() : '';
  if (req.sesion.perfil === 'bibliotecario') {
    const sql = q
      ? `SELECT l.codigo, l.isbn, l.titulo, l.edicion, l.activo,
                g.nombre AS genero, e.nombre AS editorial,
                COALESCE(array_agg(DISTINCT a.nombre)
                  FILTER (WHERE a.id_autor IS NOT NULL), ARRAY[]::varchar[]) AS autores
           FROM biblioteca.libro l
           JOIN biblioteca.genero g ON g.id_genero = l.id_genero
           JOIN biblioteca.editorial e ON e.id_editorial = l.id_editorial
           LEFT JOIN biblioteca.libro_autor la ON la.codigo_libro = l.codigo
           LEFT JOIN biblioteca.autor a ON a.id_autor = la.id_autor
          WHERE l.titulo ILIKE $1
             OR l.isbn = $2
             OR EXISTS (SELECT 1 FROM biblioteca.libro_autor x
                         JOIN biblioteca.autor ax ON ax.id_autor = x.id_autor
                        WHERE x.codigo_libro = l.codigo AND ax.nombre ILIKE $1)
          GROUP BY l.codigo, l.isbn, l.titulo, l.edicion, l.activo, g.nombre, e.nombre
          ORDER BY l.titulo`
      : `SELECT l.codigo, l.isbn, l.titulo, l.edicion, l.activo,
                g.nombre AS genero, e.nombre AS editorial,
                COALESCE(array_agg(DISTINCT a.nombre)
                  FILTER (WHERE a.id_autor IS NOT NULL), ARRAY[]::varchar[]) AS autores
           FROM biblioteca.libro l
           JOIN biblioteca.genero g ON g.id_genero = l.id_genero
           JOIN biblioteca.editorial e ON e.id_editorial = l.id_editorial
           LEFT JOIN biblioteca.libro_autor la ON la.codigo_libro = l.codigo
           LEFT JOIN biblioteca.autor a ON a.id_autor = la.id_autor
          GROUP BY l.codigo, l.isbn, l.titulo, l.edicion, l.activo, g.nombre, e.nombre
          ORDER BY l.titulo`;
    const params = q ? [`%${escaparLike(q)}%`, q] : [];
    const { rows } = await req.db.query(sql, params);
    return res.json(rows);
  }

  if (!q) {
    const { rows } = await req.db.query('SELECT * FROM biblioteca.catalogo_libros ORDER BY titulo');
    return res.json(rows);
  }
  const { rows } = await req.db.query(
    `SELECT * FROM biblioteca.catalogo_libros
      WHERE titulo ILIKE $1
         OR isbn = $2
         OR EXISTS (SELECT 1 FROM unnest(autores) AS a WHERE a ILIKE $1)
      ORDER BY titulo`,
    [`%${escaparLike(q)}%`, q]
  );
  res.json(rows);
});

/**
 * @openapi
 * /catalogos-libros:
 *   get:
 *     tags: [Libros]
 *     summary: Consultar los géneros y editoriales (solo bibliotecario)
 *     security: [{ bearerAuth: [] }]
 *     responses:
 *       200: { description: "Catálogos con sus identificadores" }
 */
rutasLibros.get('/catalogos-libros', requiere('bibliotecario'), async (req, res) => {
  const [generos, editoriales] = await Promise.all([
    req.db.query('SELECT id_genero, nombre FROM biblioteca.genero ORDER BY id_genero'),
    req.db.query('SELECT id_editorial, nombre FROM biblioteca.editorial ORDER BY id_editorial'),
  ]);
  res.json({ generos: generos.rows, editoriales: editoriales.rows });
});

/**
 * @openapi
 * /libros/{codigo}:
 *   get:
 *     tags: [Libros]
 *     summary: Obtener un libro activo por su código
 *     security: [{ bearerAuth: [] }]
 *     parameters:
 *       - in: path
 *         name: codigo
 *         required: true
 *         schema: { type: integer }
 *     responses:
 *       200: { description: "Detalle del libro" }
 *       404: { description: "Libro no encontrado" }
 */
rutasLibros.get('/libros/:codigo', requiere('lector', 'bibliotecario'), async (req, res) => {
  const { rows } = await req.db.query(
    'SELECT * FROM biblioteca.catalogo_libros WHERE codigo = $1',
    [req.params.codigo]
  );
  if (rows.length === 0) {
    return res.status(404).json({ error: 'Libro no encontrado' });
  }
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
 *             required: [isbn, titulo, edicion, id_genero, id_editorial, autores]
 *             properties:
 *               isbn: { type: string, example: "9780000000999" }
 *               titulo: { type: string, example: "Pedro Páramo" }
 *               edicion: { type: string, example: "1ra" }
 *               id_genero: { type: integer, example: 1 }
 *               id_editorial: { type: integer, example: 1 }
 *               autores: { type: array, items: { type: string }, example: ["Gabriel García Márquez"] }
 *               ejemplares: { type: integer, example: 2, minimum: 1, maximum: 100, description: "Ejemplares que se crean con el libro (1 por defecto)" }
 *     responses:
 *       201: { description: "Libro creado; el código se deriva del ISBN" }
 *       400: { description: "ISBN o datos no válidos" }
 *       409: { description: "Código o ISBN duplicado" }
 */
rutasLibros.post('/libros', requiere('bibliotecario'), async (req, res) => {
  const { isbn, titulo, edicion, id_genero, id_editorial, autores, ejemplares } = req.body ?? {};
  const cantidadEjemplares = ejemplares === undefined ? 1 : ejemplares;
  if (!Number.isInteger(cantidadEjemplares) || cantidadEjemplares < 1 || cantidadEjemplares > 100) {
    return res.status(400).json({ error: 'ejemplares debe ser un entero entre 1 y 100' });
  }

  if (typeof isbn !== 'string' || !/^\d{13}$/.test(isbn)) {
    return res.status(400).json({ error: 'El ISBN debe tener 13 dígitos' });
  }
  if (!texto(titulo) || !texto(edicion)) {
    return res.status(400).json({ error: 'Se requieren titulo y edicion' });
  }
  if (!Number.isInteger(id_genero) || !Number.isInteger(id_editorial)) {
    return res.status(400).json({ error: 'id_genero e id_editorial deben ser enteros' });
  }
  if (!Array.isArray(autores) || autores.length === 0
      || autores.some((autor) => typeof autor !== 'string' || !texto(autor))) {
    return res.status(400).json({ error: 'Se requiere al menos un autor válido' });
  }

  // El código sale del ISBN (últimos 9 dígitos como entero), igual que en la carga.
  const codigo = Number(isbn.slice(-9));
  const client = await req.db.connect();
  try {
    await client.query('BEGIN');
    const { rows } = await client.query(
      `INSERT INTO biblioteca.libro (codigo, isbn, titulo, edicion, id_genero, id_editorial)
       VALUES ($1, $2, $3, $4, $5, $6)
       RETURNING codigo, isbn, titulo, edicion, id_genero, id_editorial, activo`,
      [codigo, isbn, titulo.trim(), edicion.trim(), id_genero, id_editorial]
    );
    await guardarAutores(client, codigo, autores);
    await client.query('SELECT * FROM biblioteca.agregar_ejemplares($1, $2)', [codigo, cantidadEjemplares]);
    await client.query('COMMIT');
    res.status(201).json(rows[0]);
  } catch (err) {
    await client.query('ROLLBACK');
    throw err;
  } finally {
    client.release();
  }
});

/**
 * @openapi
 * /libros/{codigo}:
 *   patch:
 *     tags: [Libros]
 *     summary: Actualizar datos de un libro o darlo de baja (solo bibliotecario)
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
 *             properties:
 *               titulo: { type: string }
 *               edicion: { type: string }
 *               id_genero: { type: integer }
 *               id_editorial: { type: integer }
 *               activo: { type: boolean, description: "true reactiva; false inactiva" }
 *     responses:
 *       200: { description: "Libro actualizado" }
 *       400: { description: "Datos no válidos o reactivación no soportada" }
 *       404: { description: "Libro no encontrado" }
 */
rutasLibros.patch('/libros/:codigo', requiere('bibliotecario'), async (req, res) => {
  const { titulo, edicion, id_genero, id_editorial, activo, autores } = req.body ?? {};

  // Lista blanca: codigo e isbn no se pueden cambiar.
  if (titulo === undefined && edicion === undefined && id_genero === undefined
      && id_editorial === undefined && activo === undefined) {
    return res.status(400).json({ error: 'Indique al menos un campo a modificar' });
  }
  if ((titulo !== undefined && !texto(titulo)) || (edicion !== undefined && !texto(edicion))) {
    return res.status(400).json({ error: 'titulo y edicion no pueden estar vacíos' });
  }
  if ((id_genero !== undefined && !Number.isInteger(id_genero))
      || (id_editorial !== undefined && !Number.isInteger(id_editorial))) {
    return res.status(400).json({ error: 'id_genero e id_editorial deben ser enteros' });
  }
  if (activo !== undefined && typeof activo !== 'boolean') {
    return res.status(400).json({ error: 'activo debe ser true o false' });
  }
  if (autores !== undefined && (!Array.isArray(autores) || autores.length === 0
      || autores.some((autor) => typeof autor !== 'string' || !texto(autor)))) {
    return res.status(400).json({ error: 'Se requiere al menos un autor válido' });
  }

  const client = await req.db.connect();
  try {
    await client.query('BEGIN');
    // COALESCE conserva el valor actual de los campos que no llegan en la petición.
    const { rows } = await client.query(
      `UPDATE biblioteca.libro
          SET titulo       = COALESCE($2, titulo),
              edicion      = COALESCE($3, edicion),
              id_genero    = COALESCE($4, id_genero),
              id_editorial = COALESCE($5, id_editorial),
              activo       = COALESCE($6, activo)
        WHERE codigo = $1
        RETURNING codigo, isbn, titulo, edicion, id_genero, id_editorial, activo`,
      [
        req.params.codigo,
        titulo?.trim() ?? null,
        edicion?.trim() ?? null,
        id_genero ?? null,
        id_editorial ?? null,
        activo ?? null,
      ]
    );
    if (rows.length === 0) {
      await client.query('ROLLBACK');
      return res.status(404).json({ error: 'Libro no encontrado' });
    }
    if (autores !== undefined) {
      await guardarAutores(client, Number(req.params.codigo), autores);
    }
    await client.query('COMMIT');
    res.json(rows[0]);
  } catch (err) {
    await client.query('ROLLBACK');
    throw err;
  } finally {
    client.release();
  }
});

async function guardarAutores(client, codigo, autores) {
  const nombres = [...new Set(autores.map((autor) => autor.trim()))];
  if (!nombres.length) {
    throw Object.assign(new Error('Se requiere al menos un autor válido'), { code: '22023' });
  }

  await client.query('DELETE FROM biblioteca.libro_autor WHERE codigo_libro = $1', [codigo]);
  for (const nombre of nombres) {
    const { rows } = await client.query(
      `INSERT INTO biblioteca.autor (nombre) VALUES ($1)
       ON CONFLICT (nombre) DO UPDATE SET nombre = EXCLUDED.nombre
       RETURNING id_autor`,
      [nombre]
    );
    await client.query(
      'INSERT INTO biblioteca.libro_autor (codigo_libro, id_autor) VALUES ($1, $2)',
      [codigo, rows[0].id_autor]
    );
  }
}

/**
 * @openapi
 * /libros/{codigo}/ejemplares:
 *   post:
 *     tags: [Libros]
 *     summary: Registrar ejemplares nuevos de un libro existente (solo bibliotecario)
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
 *             required: [cantidad]
 *             properties:
 *               cantidad: { type: integer, example: 3, minimum: 1, maximum: 100 }
 *     responses:
 *       201: { description: "Ejemplares creados; se devuelven sus códigos" }
 *       400: { description: "Cantidad no válida" }
 *       404: { description: "Libro no encontrado" }
 *       422: { description: "El libro está inactivo" }
 */
rutasLibros.post('/libros/:codigo/ejemplares', requiere('bibliotecario'), async (req, res) => {
  const cantidad = req.body?.cantidad;
  if (!Number.isInteger(cantidad) || cantidad < 1 || cantidad > 100) {
    return res.status(400).json({ error: 'cantidad debe ser un entero entre 1 y 100' });
  }
  const { rows } = await req.db.query(
    'SELECT * FROM biblioteca.agregar_ejemplares($1, $2)',
    [req.params.codigo, cantidad]
  );
  res.status(201).json({
    codigo: Number(req.params.codigo),
    ejemplares: rows.map((fila) => Object.values(fila)[0]),
  });
});

/**
 * @openapi
 * /catalogos-libros/editoriales:
 *   post:
 *     tags: [Libros]
 *     summary: Registrar una editorial nueva (solo bibliotecario)
 *     security: [{ bearerAuth: [] }]
 *     requestBody:
 *       required: true
 *       content:
 *         application/json:
 *           schema:
 *             type: object
 *             required: [nombre]
 *             properties:
 *               nombre: { type: string, example: "Shueisha" }
 *     responses:
 *       201: { description: "Editorial registrada" }
 *       400: { description: "Nombre no válido" }
 *       409: { description: "La editorial ya existe" }
 */
rutasLibros.post('/catalogos-libros/editoriales', requiere('bibliotecario'), async (req, res) => {
  const nombre = typeof req.body?.nombre === 'string' ? req.body.nombre.trim() : '';
  if (nombre.length < 2 || nombre.length > 100) {
    return res.status(400).json({ error: 'El nombre debe tener entre 2 y 100 caracteres' });
  }
  const { rows } = await req.db.query(
    'INSERT INTO biblioteca.editorial (nombre) VALUES ($1) RETURNING id_editorial, nombre',
    [nombre]
  );
  res.status(201).json(rows[0]);
});

/**
 * @openapi
 * /catalogos-libros/generos:
 *   post:
 *     tags: [Libros]
 *     summary: Registrar un género nuevo (solo bibliotecario)
 *     security: [{ bearerAuth: [] }]
 *     requestBody:
 *       required: true
 *       content:
 *         application/json:
 *           schema:
 *             type: object
 *             required: [nombre]
 *             properties:
 *               nombre: { type: string, example: "Novela gráfica" }
 *     responses:
 *       201: { description: "Género registrado" }
 *       400: { description: "Nombre no válido" }
 *       409: { description: "El género ya existe" }
 */
rutasLibros.post('/catalogos-libros/generos', requiere('bibliotecario'), async (req, res) => {
  const nombre = typeof req.body?.nombre === 'string' ? req.body.nombre.trim() : '';
  if (nombre.length < 2 || nombre.length > 100) {
    return res.status(400).json({ error: 'El nombre debe tener entre 2 y 100 caracteres' });
  }
  const { rows } = await req.db.query(
    'INSERT INTO biblioteca.genero (nombre) VALUES ($1) RETURNING id_genero, nombre',
    [nombre]
  );
  res.status(201).json(rows[0]);
});