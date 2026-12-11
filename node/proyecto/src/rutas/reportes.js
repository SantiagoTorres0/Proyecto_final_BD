import { Router } from 'express';
import { requiere } from '../auth.js';

export const rutasReportes = Router();

const VISTAS_REPORTES = {
  'top-libros': 'reporte_top_libros',
  'lectores-que-mas-leen': 'reporte_lectores_que_mas_leen',
  'morosos': 'reporte_morosos',
  'avisos-mora': 'reporte_avisos_mora',
};

/**
 * @openapi
 * /reportes/{nombre}:
 *   get:
 *     tags: [Reportes]
 *     summary: Consultar uno de los reportes de auditoría (solo auditor)
 *     security: [{ bearerAuth: [] }]
 *     parameters:
 *       - in: path
 *         name: nombre
 *         required: true
 *         schema:
 *           type: string
 *           enum: [top-libros, lectores-que-mas-leen, morosos, avisos-mora]
 *     responses:
 *       200: { description: Filas del reporte }
 *       404: { description: Reporte no reconocido }
 */
rutasReportes.get('/reportes/:nombre', requiere('auditor'), async (req, res) => {
  const vista = VISTAS_REPORTES[req.params.nombre];
  // La lista blanca impide construir nombres arbitrarios de tablas o vistas.
  if (!vista) {
    return res.status(404).json({ error: 'Reporte no encontrado' });
  }
  const { rows } = await req.db.query(`SELECT * FROM biblioteca.${vista}`);
  res.json(rows);
});
