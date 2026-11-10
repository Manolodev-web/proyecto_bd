// backend/src/modules/defensa/defensa_ruta.ts
import { Router, Request, Response } from "express";
import { Pool } from "pg";

const router = Router();

// Conexión a la base de datos de la práctica externa (Puerto 5433 en Docker)
const poolExterna = new Pool({
  host: process.env.PG_HOST || "localhost",
  port: Number(process.env.PG_PORT_DOCKER || 5433),
  user: process.env.PG_USER || "grupo4_recoleccion",
  password: process.env.PG_PASSWORD || "grupo4",
  database: "bd_practica_externa",
});

/**
 * Endpoint para obtener la Ficha de Ruta G6
 * POST /api/defensa/ficha
 */
router.post("/ficha", async (req: Request, res: Response) => {
  const { idRuta } = req.body;

  if (!idRuta || isNaN(Number(idRuta))) {
    return res.status(400).json({ exito: false, error: "Debe ingresar un idRuta numérico válido." });
  }

  const id = Number(idRuta);

  try {
    // 1. Procedimiento con casteo explícito para evitar error de tipos desconocidos
    const spQuery = `CALL sp_g6_ficha_ruta(${id}, NULL::int, NULL::varchar, NULL::numeric, NULL::int, NULL::int);`;
    const resSP = await poolExterna.query(spQuery);
    const datosGenerales = resSP.rows[0] || {};

    // 2. Cursor de Vehículos
    const curVehQuery = `SELECT * FROM cr_g6_vehiculos_ruta(${id});`;
    const resVeh = await poolExterna.query(curVehQuery);

    // 3. Cursor de Barrenderos
    const curBarrQuery = `SELECT * FROM cr_g6_barrenderos_ruta(${id});`;
    const resBarr = await poolExterna.query(curBarrQuery);

    res.json({
      exito: true,
      ruta: {
        idRuta: datosGenerales.out_id_ruta || id,
        turno: datosGenerales.out_turno || "Sin turno",
        distancia: Number(datosGenerales.out_distancia || 0),
        nroContenedores: Number(datosGenerales.out_nro_contenedores || 0),
        nroZonas: Number(datosGenerales.out_nro_zonas || 0),
      },
      vehiculos: resVeh.rows || [],
      barrenderos: resBarr.rows || [],
    });
  } catch (error: any) {
    res.status(500).json({ exito: false, error: error.message });
  }
});

export default router;