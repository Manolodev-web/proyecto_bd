// frontend/src/modules/defensa/DefensaModule.tsx
import React, { useState } from "react";
import "./DefensaModule.css";

interface Vehiculo {
  id_camion: number;
  marca: string;
  matricula: string;
  tipo: string;
  capacidad: number;
  conductor: string;
}

interface Barrendero {
  id_persona: number;
  nombre_completo: string;
  zona: string;
  turno: string;
  equipamiento: string;
}

interface DatosRuta {
  idRuta: number;
  turno: string;
  distancia: number;
  nroContenedores: number;
  nroZonas: number;
}

interface DefensaModuleProps {
  gestor?: string;
}

export const DefensaModule: React.FC<DefensaModuleProps> = () => {
  const [idRutaInput, setIdRutaInput] = useState<string>("1");
  const [cargando, setCargando] = useState<boolean>(false);
  const [error, setError] = useState<string | null>(null);

  const [ruta, setRuta] = useState<DatosRuta | null>(null);
  const [vehiculos, setVehiculos] = useState<Vehiculo[]>([]);
  const [barrenderos, setBarrenderos] = useState<Barrendero[]>([]);

  const consultarFicha = async (e?: React.FormEvent) => {
    if (e) e.preventDefault();
    if (!idRutaInput.trim()) return;

    setCargando(true);
    setError(null);

    try {
      const resp = await fetch("http://localhost:4000/api/defensa/ficha", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ idRuta: Number(idRutaInput) }),
      });

      const data = await resp.json();
      if (!data.exito) {
        throw new Error(data.error || "Error al consultar la ruta");
      }

      setRuta(data.ruta);
      setVehiculos(data.vehiculos);
      setBarrenderos(data.barrenderos);
    } catch (err: any) {
      setError(err.message);
      setRuta(null);
      setVehiculos([]);
      setBarrenderos([]);
    } finally {
      setCargando(false);
    }
  };

  return (
    <div className="defensa-layout">
      {/* 1. Encabezado Oficial del Formulario */}
      <div className="defensa-top-bar">
        <div>
          <span className="defensa-tag"></span>
          <h1 className="defensa-titulo-principal"></h1>
        </div>
        <div className="defensa-badge-g6">
          <div></div>
          <div style={{ fontSize: "12px", color: "#64748b", fontWeight: 600 }}></div>
        </div>
      </div>


      {/* 2. Marco Principal: FICHA DE RUTA */}
      <div className="ficha-marco-exterior">
        <h2 className="ficha-encabezado-centro">FICHA DE RUTA</h2>

        <div className="ficha-cuerpo-grid">
          {/* ================= COLUMNA IZQUIERDA ================= */}
          <div className="ficha-columna-izquierda">
            {/* Input idRuta */}
            <form onSubmit={consultarFicha} className="ficha-fila-ruta">
              <label className="ficha-label-campo">idRuta:</label>
              <input
                type="number"
                min="1"
                max="20"
                value={idRutaInput}
                onChange={(e) => setIdRutaInput(e.target.value)}
                className="ficha-input-id"
                placeholder="1"
              />
              <button
                type="submit"
                disabled={cargando}
                className="ficha-btn-consultar"
              >
                {cargando ? "Consultando..." : "Consultar"}
              </button>
            </form>

            {error && (
              <div className="ficha-alerta-error">
                ⚠️ {error}
              </div>
            )}

            {/* Recuadro de Barrenderos */}
            <div className="ficha-bloque-seccion">
              <label className="ficha-label-campo">Barrenderos:</label>
              <div className="ficha-recuadro-contenido">
                {barrenderos.length > 0 ? (
                  barrenderos.map((b, idx) => (
                    <div key={idx} className="ficha-item-lista">
                      <div>
                        <strong>#{b.id_persona} — {b.nombre_completo}</strong>
                        <div style={{ color: "#64748b", fontSize: "11px" }}>
                          Zona: <b>{b.zona}</b> | Turno: {b.turno}
                        </div>
                      </div>
                      <span style={{ background: "#fef3c7", color: "#92400e", padding: "2px 6px", borderRadius: "4px", fontSize: "10px", fontWeight: 700 }}>
                        {b.equipamiento}
                      </span>
                    </div>
                  ))
                ) : (
                  <div className="ficha-vacio-texto">
                    {cargando ? "Recorriendo cursor de barrenderos..." : "Sin barrenderos asignados o ingrese una ruta para consultar."}
                  </div>
                )}
              </div>
            </div>

            {/* Recuadro de Vehículos */}
            <div className="ficha-bloque-seccion">
              <label className="ficha-label-campo">Vehiculos:</label>
              <div className="ficha-recuadro-contenido">
                {vehiculos.length > 0 ? (
                  vehiculos.map((v, idx) => (
                    <div key={idx} className="ficha-item-lista">
                      <div>
                        <strong style={{ color: "#1d4ed8" }}>
                          Camión #{v.id_camion}: {v.marca} ({v.matricula})
                        </strong>
                        <div style={{ color: "#64748b", fontSize: "11px" }}>
                          Tipo: {v.tipo} | Capacidad: {v.capacidad} Lts
                        </div>
                      </div>
                      <span style={{ background: "#d1fae5", color: "#065f46", padding: "2px 8px", borderRadius: "4px", fontSize: "11px", fontWeight: 700 }}>
                        Chofer: {v.conductor}
                      </span>
                    </div>
                  ))
                ) : (
                  <div className="ficha-vacio-texto">
                    {cargando ? "Recorriendo cursor de vehículos..." : "Sin vehículos asignados o ingrese una ruta para consultar."}
                  </div>
                )}
              </div>
            </div>
          </div>

          {/* Divisor vertical */}
          <div className="ficha-divisor-vertical" />

          {/* ================= COLUMNA DERECHA ================= */}
          <div className="ficha-columna-derecha">
            <h3 className="ficha-titulo-datos-gen">Datos Generales</h3>

            <div className="ficha-fila-dato-general">
              <span className="ficha-label-derecha">Nro Contenedores:</span>
              <div className="ficha-cajetin-numero">
                {ruta ? ruta.nroContenedores : "—"}
              </div>
            </div>

            <div className="ficha-fila-dato-general">
              <span className="ficha-label-derecha">Nro de Zonas:</span>
              <div className="ficha-cajetin-numero">
                {ruta ? ruta.nroZonas : "—"}
              </div>
            </div>

          </div>
        </div>
      </div>
    </div>
  );
};

export default DefensaModule;