// backend/src/conexiones/db.ts
import dotenv from "dotenv";
import { Pool as PgPool } from "pg";
import mysql from "mysql2/promise";
import sql from "mssql";
import oracledb from "oracledb";

dotenv.config();
oracledb.outFormat = oracledb.OUT_FORMAT_OBJECT;

/**
 * Normaliza las claves de los objetos a minúsculas
 * (Oracle devuelve por defecto MAYÚSCULAS: ID_RUTA -> id_ruta)
 */
function normalizarClaves(filas: any[]): any[] {
  if (!Array.isArray(filas)) return filas;
  return filas.map((fila) => {
    if (typeof fila !== "object" || fila === null) return fila;
    const objNormalizado: any = {};
    for (const clave of Object.keys(fila)) {
      objNormalizado[clave.toLowerCase()] = fila[clave];
    }
    return objNormalizado;
  });
}

/**
 * Obtiene la configuración de conexión leyendo de las variables de entorno o valores por defecto
 */
export function obtenerConfiguracion(gestor: string, entorno: string = "docker") {
  const esDocker = entorno.toLowerCase() === "docker";
  const motor = gestor.toLowerCase();

  switch (motor) {
    case "postgres":
    case "postgresql":
      return {
        host: process.env.PG_HOST || "localhost",
        port: Number(esDocker ? (process.env.PG_PORT_DOCKER || 5433) : (process.env.PG_PORT_LOCAL || 5432)),
        user: process.env.PG_USER || "grupo4_recoleccion",
        password: process.env.PG_PASSWORD || "grupo4",
        database: process.env.PG_DATABASE || "bd_recoleccion",
      };

    case "mysql":
      return {
        host: process.env.MYSQL_HOST || "localhost",
        port: Number(esDocker ? (process.env.MYSQL_PORT_DOCKER || 3307) : (process.env.MYSQL_PORT_LOCAL || 3306)),
        user: process.env.MYSQL_USER || "grupo4_recoleccion",
        password: process.env.MYSQL_PASSWORD || "grupo4",
        database: process.env.MYSQL_DATABASE || "bd_recoleccion",
      };

    case "sqlserver":
      return {
        server: process.env.SQLSERVER_HOST || "localhost",
        port: Number(process.env.SQLSERVER_PORT) || 1433,
        user: process.env.SQLSERVER_USER || "sa",
        password: process.env.SQLSERVER_PASSWORD || "AdminPasswordGrupo4!",
        database: process.env.SQLSERVER_DATABASE || "bd_recoleccion",
        options: { encrypt: false, trustServerCertificate: true },
      };

    case "oracle":
      return {
        host: process.env.ORACLE_HOST || "localhost",
        // Puerto externo 1522 definido en docker-compose y la guía técnica
        port: Number(process.env.ORACLE_PORT || 1522),
        user: process.env.ORACLE_USER || "grupo4_recoleccion",
        password: process.env.ORACLE_PASSWORD || "grupo4",
        service: process.env.ORACLE_SERVICE || "FREEPDB1",
      };

    default:
      throw new Error(`Gestor no soportado: ${gestor}`);
  }
}

/**
 * Prueba la conexión contra el motor solicitado
 */
export async function probarConexion(gestor: string, entorno: string = "docker") {
  const motor = gestor.toLowerCase();
  const cfg = obtenerConfiguracion(motor, entorno) as any;

  switch (motor) {
    case "postgres":
    case "postgresql": {
      const pool = new PgPool({ ...cfg, connectionTimeoutMillis: 4000 });
      const cliente = await pool.connect();
      const res = await cliente.query("SELECT 1 AS conectado;");
      cliente.release();
      await pool.end();
      return { gestor: "PostgreSQL", entorno, puerto: cfg.port, estado: "Conectado exitosamente", datos: res.rows };
    }
    case "mysql": {
      const conexion = await mysql.createConnection({ ...cfg, connectTimeout: 4000 });
      const [rows] = await conexion.query("SELECT 1 AS conectado;");
      await conexion.end();
      return { gestor: "MySQL", entorno, puerto: cfg.port, estado: "Conectado exitosamente", datos: rows };
    }
    case "sqlserver": {
      const pool = await sql.connect(cfg);
      const res = await pool.request().query("SELECT 1 AS conectado;");
      await pool.close();
      return { gestor: "SQL Server", entorno, puerto: cfg.port, estado: "Conectado exitosamente", datos: res.recordset };
    }
    case "oracle": {
      const conexion = await oracledb.getConnection({
        user: cfg.user,
        password: cfg.password,
        connectString: `${cfg.host}:${cfg.port}/${cfg.service}`,
      });
      const res = await conexion.execute("SELECT 1 AS CONECTADO FROM DUAL");
      await conexion.close();
      return { gestor: "Oracle", entorno, puerto: cfg.port, estado: "Conectado exitosamente", datos: res.rows || [] };
    }
    default:
      throw new Error(`Gestor no soportado: ${gestor}`);
  }
}

/**
 * Ejecuta consultas dinámicas, procedimientos y cursores adaptándose al gestor
 */
export async function ejecutarConsulta(gestor: string, sqlQuery: string, entorno: string = "docker") {
  const motor = gestor.toLowerCase();
  const cfg = obtenerConfiguracion(motor, entorno) as any;

  switch (motor) {
    case "postgres":
    case "postgresql": {
      const pool = new PgPool({ ...cfg, connectionTimeoutMillis: 5000 });
      const res = await pool.query(sqlQuery);
      await pool.end();
      if (Array.isArray(res)) {
        return normalizarClaves(res[res.length - 1].rows || [{ mensaje: "Sentencia ejecutada con éxito" }]);
      }
      return normalizarClaves(res.rows || [{ filas_afectadas: res.rowCount ?? 0 }]);
    }

    case "mysql": {
      const conexion = await mysql.createConnection({ ...cfg, connectTimeout: 5000, multipleStatements: true });
      const [rows] = await conexion.query(sqlQuery);
      await conexion.end();
      if (Array.isArray(rows) && Array.isArray(rows[0])) {
        return normalizarClaves(rows[0]);
      }
      return normalizarClaves(Array.isArray(rows) ? rows : [rows]);
    }

    case "sqlserver": {
      const pool = await sql.connect(cfg);
      const res = await pool.request().query(sqlQuery);
      await pool.close();
      return normalizarClaves(res.recordset || [{ filas_afectadas: res.rowsAffected[0] ?? 0 }]);
    }

    case "oracle": {
      const conexion = await oracledb.getConnection({
        user: cfg.user,
        password: cfg.password,
        connectString: `${cfg.host}:${cfg.port}/${cfg.service}`,
      });

      const res = await conexion.execute(sqlQuery, [], { autoCommit: true });
      await conexion.close();

      // Procesa resultados implícitos de procedimientos con DBMS_SQL.RETURN_RESULT
      if ((res as any).implicitResults && (res as any).implicitResults.length > 0) {
        return normalizarClaves((res as any).implicitResults[0]);
      }

      // Procesa consultas SELECT regulares y funciones PIPELINED
      if (res.rows && res.rows.length > 0) {
        return normalizarClaves(res.rows as any[]);
      }

      return [{ filas_afectadas: res.rowsAffected ?? 0 }];
    }

    default:
      throw new Error(`Gestor ${gestor} no disponible.`);
  }
}