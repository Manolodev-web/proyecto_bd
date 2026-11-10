// backend/src/modules/5_almacen/almacen_ruta.ts
import { Router, Request, Response } from "express";
import { ejecutarConsulta } from "../../conexiones/db.js";

const router = Router();

/**
 * 1. Monitoreo de Stock Actual de Insumos
 * Frontend: GET /api/almacen/insumos?gestor=...
 */
router.get("/insumos", async (req: Request, res: Response) => {
  const gestor = (req.query.gestor as string) || (req.headers["x-database-engine"] as string) || "postgres";
  const entorno = (req.headers["x-database-env"] as string) || "docker";
  const motor = gestor.toLowerCase();

  const sql = "SELECT id_insumo, nombre, descripcion, cantidad FROM INSUMO ORDER BY id_insumo ASC;";
  try {
    const result = await ejecutarConsulta(motor, sql, entorno);
    res.json(result);
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

/**
 * 2. Cursor Explícito: cr_balance_general_insumos
 * Frontend: GET /api/almacen/balance-cursor?gestor=...
 */
router.get("/balance-cursor", async (req: Request, res: Response) => {
  const gestor = (req.query.gestor as string) || (req.headers["x-database-engine"] as string) || "postgres";
  const entorno = (req.headers["x-database-env"] as string) || "docker";
  const motor = gestor.toLowerCase();

  let sql = "";
  switch (motor) {
    case "postgres":
    case "postgresql":
      sql = "SELECT * FROM cr_balance_general_insumos(NULL);";
      break;
    case "mysql":
      sql = "CALL cr_balance_general_insumos(NULL);";
      break;
    case "sqlserver":
      sql = "EXEC cr_balance_general_insumos NULL;";
      break;
    case "oracle":
      sql = "SELECT * FROM TABLE(cr_balance_general_insumos(NULL));";
      break;
  }

  try {
    const result = await ejecutarConsulta(motor, sql, entorno);
    res.json({ success: true, data: result || [] });
  } catch (error: any) {
    res.status(500).json({ success: false, error: error.message });
  }
});

/**
 * 3. Función Analítica: fn_auditoria_consumo_insumos_empleado
 * Frontend: GET /api/almacen/kardex/:ci?anio=...&gestor=...
 */
router.get("/kardex/:ci", async (req: Request, res: Response) => {
  const { ci } = req.params;
  const { anio, gestor } = req.query;
  const entorno = (req.headers["x-database-env"] as string) || "docker";
  const motor = ((gestor as string) || (req.headers["x-database-engine"] as string) || "postgres").toLowerCase();
  const anioActual = anio || new Date().getFullYear();

  let sql = "";
  switch (motor) {
    case "postgres":
    case "postgresql":
      sql = `SELECT * FROM fn_auditoria_consumo_insumos_empleado(${Number(ci)}, ${Number(anioActual)});`;
      break;
    case "mysql":
      sql = `CALL fn_auditoria_consumo_insumos_empleado(${Number(ci)}, ${Number(anioActual)});`;
      break;
    case "sqlserver":
      sql = `SELECT * FROM fn_auditoria_consumo_insumos_empleado(${Number(ci)}, ${Number(anioActual)});`;
      break;
    case "oracle":
      sql = `SELECT * FROM TABLE(fn_auditoria_consumo_insumos_empleado(${Number(ci)}, ${Number(anioActual)}));`;
      break;
  }

  try {
    const result = await ejecutarConsulta(motor, sql, entorno);
    if (!result || result.length === 0) {
      return res.status(404).json({ error: `Sin registros de consumo para el CI ${ci}.` });
    }
    res.json(result[0]);
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

/**
 * 4. Despacho a Operario: Dispara el Trigger tg_control_y_descuento_stock_insumo
 * Frontend: POST /api/almacen/entregas
 */
router.post("/entregas", async (req: Request, res: Response) => {
  const { id_insumo, ci, fecha, cantidad, gestor } = req.body;
  const entorno = (req.headers["x-database-env"] as string) || "docker";
  const motor = (gestor || (req.headers["x-database-engine"] as string) || "postgres").toLowerCase();

  if (!id_insumo || !ci || !cantidad) {
    return res.status(400).json({ success: false, message: "Faltan parámetros obligatorios de despacho." });
  }

  const f = fecha || new Date().toISOString().split("T")[0];
  let sql = "";

  switch (motor) {
    case "postgres":
    case "postgresql":
      sql = `INSERT INTO ENTREGA (id_insumo, ci, fecha, cantidad) VALUES (${Number(id_insumo)}, ${Number(ci)}, '${f}'::date, ${Number(cantidad)});`;
      break;
    case "mysql":
      sql = `INSERT INTO ENTREGA (id_insumo, ci, fecha, cantidad) VALUES (${Number(id_insumo)}, ${Number(ci)}, '${f}', ${Number(cantidad)});`;
      break;
    case "sqlserver":
      sql = `INSERT INTO ENTREGA (id_insumo, ci, fecha, cantidad) VALUES (${Number(id_insumo)}, ${Number(ci)}, '${f}', ${Number(cantidad)});`;
      break;
    case "oracle":
      sql = `INSERT INTO ENTREGA (id_insumo, ci, fecha, cantidad) VALUES (${Number(id_insumo)}, ${Number(ci)}, TO_DATE('${f}', 'YYYY-MM-DD'), ${Number(cantidad)});`;
      break;
  }

  try {
    await ejecutarConsulta(motor, sql, entorno);
    res.status(201).json({
      success: true,
      mensaje: `Despacho registrado correctamente. El Trigger descontó ${cantidad} unidades del inventario.`,
    });
  } catch (error: any) {
    // Captura el bloqueo por quiebre de stock del Trigger
    res.status(400).json({ success: false, message: error.message });
  }
});

export default router;