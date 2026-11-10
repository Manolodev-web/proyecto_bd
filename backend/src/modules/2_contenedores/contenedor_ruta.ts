// backend/src/modules/2_contenedores/contenedor_ruta.ts
import { Router, Request, Response } from "express";
import { ejecutarConsulta } from "../../conexiones/db.js";

const router = Router();

/**
 * 1. Cursor Explícito: cr_reporte_desgaste_contenedores
 * Frontend: GET /api/contenedores/desgaste/:gestor?id_ruta=...&estado=...
 */
router.get("/desgaste/:gestor", async (req: Request, res: Response) => {
  const { gestor } = req.params;
  const { id_ruta, estado } = req.query;
  const entorno = (req.headers["x-database-env"] as string) || "docker";
  const motor = (gestor || "postgres").toLowerCase();

  const rutaVal = id_ruta && !isNaN(Number(id_ruta)) ? Number(id_ruta) : "NULL";
  const estadoVal = estado && estado !== "TODOS" ? `'${estado}'` : "NULL";

  let sql = "";
  switch (motor) {
    case "postgres":
    case "postgresql":
      sql = `SELECT * FROM cr_reporte_desgaste_contenedores(${rutaVal}, ${estadoVal});`;
      break;
    case "mysql":
      sql = `CALL cr_reporte_desgaste_contenedores(${rutaVal}, ${estadoVal});`;
      break;
    case "sqlserver":
      sql = `EXEC cr_reporte_desgaste_contenedores ${rutaVal}, ${estadoVal};`;
      break;
    case "oracle":
      sql = `SELECT * FROM TABLE(cr_reporte_desgaste_contenedores(${rutaVal}, ${estadoVal}));`;
      break;
  }

  try {
    const resultado = await ejecutarConsulta(motor, sql, entorno);
    res.json({
      success: true,
      mensaje: `Diagnóstico de contenedores obtenido correctamente desde ${motor}`,
      data: resultado || [],
    });
  } catch (error: any) {
    res.status(500).json({ success: false, mensaje: error.message });
  }
});

/**
 * 2. Procedimiento Almacenado: sp_actualizar_estado_contenedor (Trigger tg_historial_estado_contenedor)
 * Frontend: POST /api/contenedores/actualizar-estado
 */
router.post("/actualizar-estado", async (req: Request, res: Response) => {
  const { gestor, idContenedor, idRuta, nuevoEstado } = req.body;
  const entorno = (req.headers["x-database-env"] as string) || "docker";
  const motor = (gestor || (req.headers["x-database-engine"] as string) || "postgres").toLowerCase();

  if (!idContenedor || !idRuta || !nuevoEstado) {
    return res.status(400).json({
      success: false,
      mensaje: "Faltan parámetros obligatorios: idContenedor, idRuta y nuevoEstado.",
    });
  }

  let sql = "";
  switch (motor) {
    case "postgres":
    case "postgresql":
      sql = `CALL sp_actualizar_estado_contenedor(${Number(idContenedor)}, ${Number(idRuta)}, '${nuevoEstado}');`;
      break;
    case "mysql":
      sql = `CALL sp_actualizar_estado_contenedor(${Number(idContenedor)}, ${Number(idRuta)}, '${nuevoEstado}');`;
      break;
    case "sqlserver":
      sql = `EXEC sp_actualizar_estado_contenedor ${Number(idContenedor)}, ${Number(idRuta)}, '${nuevoEstado}';`;
      break;
    case "oracle":
      sql = `BEGIN sp_actualizar_estado_contenedor(${Number(idContenedor)}, ${Number(idRuta)}, '${nuevoEstado}'); END;`;
      break;
  }

  try {
    await ejecutarConsulta(motor, sql, entorno);
    res.json({
      success: true,
      codigo: 200,
      mensaje: `Estado del contenedor #${idContenedor} en Ruta #${idRuta} actualizado a '${nuevoEstado}'. Auditoría registrada vía Trigger.`,
    });
  } catch (error: any) {
    res.status(500).json({ success: false, mensaje: error.message });
  }
});

export default router;