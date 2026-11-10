// backend/src/server.ts
import express, { Request, Response } from "express";
import cors from "cors";
import dotenv from "dotenv";
import { probarConexion, ejecutarConsulta } from "./conexiones/db.js";

// Enrutadores de los 5 módulos base
import rutasRouter from "./modules/1_rutas/rutas_ruta.js";
import contenedoresRouter from "./modules/2_contenedores/contenedor_ruta.js";
import flotaRouter from "./modules/3_flota/flota_ruta.js";
import personalRouter from "./modules/4_personal/personal_ruta.js";
import almacenRouter from "./modules/5_almacen/almacen_ruta.js";

// Módulo de práctica externa
import defensaRouter from "./modules/defensa/defensa_ruta.js";

dotenv.config();

const app = express();
const PORT = process.env.PORT || 4000;

app.use(cors());
app.use(express.json());

// Endpoints de salud y verificación
app.get("/api/health", (_req: Request, res: Response) => {
  res.json({
    estado: "OK",
    mensaje: "Servidor Backend Multi-Gestor Grupo 4 activo",
    puerto: PORT,
    timestamp: new Date().toISOString(),
  });
});

app.post("/api/conectar", async (req: Request, res: Response) => {
  const { gestor, entorno } = req.body;
  const env = (req.headers["x-database-env"] as string) || entorno || "docker";

  try {
    const resultado = await probarConexion(gestor || "postgres", env);
    res.json({ exito: true, resultado });
  } catch (error: any) {
    res.status(500).json({
      exito: false,
      gestor,
      entorno: env,
      error: error.message || "Fallo de conexión al motor",
    });
  }
});

app.post("/api/query", async (req: Request, res: Response) => {
  const { gestor, sql, entorno } = req.body;
  const env = (req.headers["x-database-env"] as string) || entorno || "docker";

  if (!gestor || !sql) {
    return res.status(400).json({
      exito: false,
      error: "Debe proporcionar el 'gestor' y la sentencia 'sql'.",
    });
  }

  const tiempoInicio = Date.now();
  try {
    const filas = await ejecutarConsulta(gestor, sql, env);
    res.json({
      exito: true,
      gestor,
      entorno: env,
      totalFilas: Array.isArray(filas) ? filas.length : 1,
      tiempoMs: Date.now() - tiempoInicio,
      datos: filas,
    });
  } catch (error: any) {
    res.status(500).json({
      exito: false,
      gestor,
      entorno: env,
      error: error.message || "Error al ejecutar la consulta SQL",
    });
  }
});

// Montaje de rutas
app.use("/api/rutas", rutasRouter);
app.use("/api/contenedores", contenedoresRouter);
app.use("/api/flota", flotaRouter);
app.use("/api/personal", personalRouter);
app.use("/api/almacen", almacenRouter);
app.use("/api/defensa", defensaRouter);

app.listen(PORT, () => {
  console.log(`================================================================`);
  console.log(`🚀 Servidor Backend Activo en: http://localhost:${PORT}`);
  console.log(`   - 1. Rutas        -> /api/rutas`);
  console.log(`   - 2. Contenedores -> /api/contenedores`);
  console.log(`   - 3. Flota        -> /api/flota`);
  console.log(`   - 4. Personal     -> /api/personal`);
  console.log(`   - 5. Almacén      -> /api/almacen`);
  console.log(`   - 6. Defensa G6   -> /api/defensa`);
  console.log(`================================================================`);
});

export default app;