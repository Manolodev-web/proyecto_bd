// backend/src/modules/3_flota/flota_ruta.ts
import { Router, Request, Response } from "express";
import { ejecutarConsulta } from "../../conexiones/db.js";

const router = Router();

/**
 * 1. Procedimiento Almacenado: sp_consultar_disponibilidad_vehiculo
 * Frontend: POST /api/flota/verificar-disponibilidad
 */
router.post("/verificar-disponibilidad", async (req: Request, res: Response) => {
  const { gestor, id_vehiculo, fecha, turno } = req.body;
  const entorno = (req.headers["x-database-env"] as string) || "local";
  const motor = (gestor || (req.headers["x-database-engine"] as string) || "postgres").toLowerCase();

  if (!id_vehiculo) {
    return res.status(400).json({ exito: false, error: "Debe ingresar un ID de Vehículo válido." });
  }

  const f = fecha || "2026-01-05";
  const t = turno || "MANANA";
  let sql = "";

  switch (motor) {
    case "postgres":
    case "postgresql":
      sql = `CALL sp_consultar_disponibilidad_vehiculo(${Number(id_vehiculo)}, '${f}'::date, '${t}'::varchar, NULL, NULL, NULL, NULL, NULL, NULL);`;
      break;
    case "mysql":
      sql = `CALL sp_consultar_disponibilidad_vehiculo(${Number(id_vehiculo)}, '${f}', '${t}');`;
      break;
    case "sqlserver":
      sql = `EXEC sp_consultar_disponibilidad_vehiculo @p_id_vehiculo=${Number(id_vehiculo)}, @p_fecha='${f}', @p_turno='${t}';`;
      break;
    case "oracle":
      sql = `BEGIN sp_consultar_disponibilidad_vehiculo(${Number(id_vehiculo)}, TO_DATE('${f}', 'YYYY-MM-DD'), '${t}'); END;`;
      break;
  }

  try {
    const filas = await ejecutarConsulta(motor, sql, entorno);
    if (!filas || filas.length === 0) {
      return res.status(404).json({ exito: false, error: `Vehículo #${id_vehiculo} no encontrado.` });
    }
    res.json({ exito: true, datos: filas[0] });
  } catch (error: any) {
    res.status(500).json({ exito: false, error: error.message });
  }
});

/**
 * 2. Cursor Explícito: cr_auditoria_carga_trabajo_vehiculo
 * Frontend: POST /api/flota/auditoria-carga
 */
router.post("/auditoria-carga", async (req: Request, res: Response) => {
  const { gestor, fecha_inicio, fecha_fin } = req.body;
  const entorno = (req.headers["x-database-env"] as string) || "local";
  const motor = (gestor || (req.headers["x-database-engine"] as string) || "postgres").toLowerCase();

  const inicio = fecha_inicio || "2026-01-01";
  const fin = fecha_fin || "2026-09-30";
  let sql = "";

  switch (motor) {
    case "postgres":
    case "postgresql":
      sql = `SELECT * FROM cr_auditoria_carga_trabajo_vehiculo('${inicio}'::date, '${fin}'::date);`;
      break;
    case "mysql":
      sql = `CALL cr_auditoria_carga_trabajo_vehiculo('${inicio}', '${fin}');`;
      break;
    case "sqlserver":
      sql = `EXEC cr_auditoria_carga_trabajo_vehiculo '${inicio}', '${fin}';`;
      break;
    case "oracle":
      sql = `SELECT * FROM TABLE(cr_auditoria_carga_trabajo_vehiculo(TO_DATE('${inicio}', 'YYYY-MM-DD'), TO_DATE('${fin}', 'YYYY-MM-DD')));`;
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