// backend/src/modules/1_rutas/rutas_ruta.ts
import { Router, Request, Response } from "express";
import { ejecutarConsulta } from "../../conexiones/db.js";

const router = Router();

/**
 * 1. Procedimiento Almacenado: sp_consultar_trazabilidad_ruta
 * Frontend: POST /api/rutas/trazabilidad
 */
router.post("/trazabilidad", async (req: Request, res: Response) => {
  const { gestor, id_ruta, fecha } = req.body;
  const entorno = (req.headers["x-database-env"] as string) || "local";
  const motor = (gestor || (req.headers["x-database-engine"] as string) || "postgres").toLowerCase();

  if (!id_ruta) {
    return res.status(400).json({ exito: false, error: "Debe ingresar un ID de Ruta válido." });
  }

  const f = fecha || "2026-01-11";
  let sql = "";

  switch (motor) {
    case "postgres":
    case "postgresql":
      sql = `CALL sp_consultar_trazabilidad_ruta(${Number(id_ruta)}, '${f}'::date, NULL, NULL, NULL, NULL, NULL, NULL);`;
      break;
    case "mysql":
      sql = `CALL sp_consultar_trazabilidad_ruta(${Number(id_ruta)}, '${f}');`;
      break;
    case "sqlserver":
      sql = `EXEC sp_consultar_trazabilidad_ruta @p_id_ruta=${Number(id_ruta)}, @p_fecha='${f}';`;
      break;
    case "oracle":
      sql = `BEGIN sp_consultar_trazabilidad_ruta(${Number(id_ruta)}, TO_DATE('${f}', 'YYYY-MM-DD')); END;`;
      break;
  }

  try {
    const filas = await ejecutarConsulta(motor, sql, entorno);
    if (!filas || filas.length === 0) {
      return res.status(404).json({ exito: false, error: `Ruta #${id_ruta} no encontrada.` });
    }
    res.json({ exito: true, datos: filas[0] });
  } catch (error: any) {
    res.status(500).json({ exito: false, error: error.message });
  }
});

/**
 * 2. Cursor Explícito: cr_recorrer_contenedores_ruta
 * Frontend: POST /api/rutas/contenedores-tramo
 */
router.post("/contenedores-tramo", async (req: Request, res: Response) => {
  const { gestor, id_ruta } = req.body;
  const entorno = (req.headers["x-database-env"] as string) || "local";
  const motor = (gestor || (req.headers["x-database-engine"] as string) || "postgres").toLowerCase();

  if (!id_ruta) {
    return res.status(400).json({ exito: false, error: "Debe ingresar un ID de Ruta válido." });
  }

  let sql = "";
  switch (motor) {
    case "postgres":
    case "postgresql":
      sql = `SELECT * FROM cr_recorrer_contenedores_ruta(${Number(id_ruta)});`;
      break;
    case "mysql":
      sql = `CALL cr_recorrer_contenedores_ruta(${Number(id_ruta)});`;
      break;
    case "sqlserver":
      sql = `EXEC cr_recorrer_contenedores_ruta @p_id_ruta=${Number(id_ruta)};`;
      break;
    case "oracle":
      sql = `SELECT * FROM TABLE(cr_recorrer_contenedores_ruta(${Number(id_ruta)}));`;
      break;
  }

  try {
    const filas = await ejecutarConsulta(motor, sql, entorno);
    res.json({ exito: true, totalFilas: filas ? filas.length : 0, datos: filas || [] });
  } catch (error: any) {
    res.status(500).json({ exito: false, error: error.message });
  }
});

export default router;