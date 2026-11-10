-- =========================================================================
-- MÓDULO DEFENSA (G6 - RECOLECCIÓN DE BASURA)
-- BASE DE DATOS: bd_practica_externa (PostgreSQL 16)
-- =========================================================================

-- 1. FUNCIONES ANALÍTICAS (0 INSERTs)
CREATE OR REPLACE FUNCTION fn_g6_contar_contenedores_ruta(p_id_ruta INT)
RETURNS INT AS $$
DECLARE
    v_total INT;
BEGIN
    SELECT COUNT(*) INTO v_total FROM CONTENEDOR WHERE idRuta = p_id_ruta;
    RETURN COALESCE(v_total, 0);
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_g6_contar_zonas_ruta(p_id_ruta INT)
RETURNS INT AS $$
DECLARE
    v_total INT;
BEGIN
    SELECT COUNT(DISTINCT idZona) INTO v_total FROM PERTENECE WHERE idRuta = p_id_ruta;
    RETURN COALESCE(v_total, 0);
END;
$$ LANGUAGE plpgsql;

-- 2. PROCEDIMIENTO PRINCIPAL (FICHA DE RUTA CON INOUT PARA EVITAR ERROR DE TIPOS)
CREATE OR REPLACE PROCEDURE sp_g6_ficha_ruta(
    IN p_id_ruta INT,
    INOUT out_id_ruta INT DEFAULT NULL,
    INOUT out_turno VARCHAR DEFAULT NULL,
    INOUT out_distancia NUMERIC DEFAULT NULL,
    INOUT out_nro_contenedores INT DEFAULT NULL,
    INOUT out_nro_zonas INT DEFAULT NULL
)
LANGUAGE plpgsql AS $$
BEGIN
    SELECT idRuta, turnoRuta, distancia
    INTO out_id_ruta, out_turno, out_distancia
    FROM RUTA
    WHERE idRuta = p_id_ruta;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'La ruta #% no existe en la base de datos.', p_id_ruta;
    END IF;

    out_nro_contenedores := fn_g6_contar_contenedores_ruta(p_id_ruta);
    out_nro_zonas := fn_g6_contar_zonas_ruta(p_id_ruta);
END;
$$;

-- 3. CURSOR EXPLÍCITO: VEHÍCULOS ASIGNADOS
CREATE OR REPLACE FUNCTION cr_g6_vehiculos_ruta(p_id_ruta INT)
RETURNS TABLE (
    id_camion INT,
    marca VARCHAR,
    matricula VARCHAR,
    tipo VARCHAR,
    capacidad INT,
    conductor VARCHAR
) AS $$
DECLARE
    cur_v CURSOR FOR
        SELECT c.idCamion, c.marca, c.nroMatricula, c.tipoCamion, c.capacidadCamion,
               COALESCE(p.nombre || ' ' || p.paterno || ' ' || COALESCE(p.materno, ''), 'Sin Conductor')
        FROM CAMION c
        LEFT JOIN CONDUCTOR cond ON c.idPersona = cond.idPersona
        LEFT JOIN PERSONA p ON cond.idPersona = p.idPersona
        WHERE c.idRuta = p_id_ruta
        ORDER BY c.idCamion ASC;
BEGIN
    OPEN cur_v;
    LOOP
        FETCH cur_v INTO id_camion, marca, matricula, tipo, capacidad, conductor;
        EXIT WHEN NOT FOUND;
        RETURN NEXT;
    END LOOP;
    CLOSE cur_v;
END;
$$ LANGUAGE plpgsql;

-- 4. CURSOR EXPLÍCITO: BARRENDEROS EN LAS ZONAS DE LA RUTA
CREATE OR REPLACE FUNCTION cr_g6_barrenderos_ruta(p_id_ruta INT)
RETURNS TABLE (
    id_persona INT,
    nombre_completo VARCHAR,
    zona VARCHAR,
    turno VARCHAR,
    equipamiento VARCHAR
) AS $$
DECLARE
    cur_b CURSOR FOR
        SELECT DISTINCT p.idPersona,
               p.nombre || ' ' || p.paterno || ' ' || COALESCE(p.materno, ''),
               z.nombre,
               br.turnoBarre,
               brd.equipamiento
        FROM PERTENECE pe
        JOIN ZONA z ON pe.idZona = z.idZona
        JOIN BARRE br ON z.idZona = br.idZona
        JOIN BARRENDERO brd ON br.idPersona = brd.idPersona
        JOIN PERSONA p ON brd.idPersona = p.idPersona
        WHERE pe.idRuta = p_id_ruta
        ORDER BY p.idPersona ASC;
BEGIN
    OPEN cur_b;
    LOOP
        FETCH cur_b INTO id_persona, nombre_completo, zona, turno, equipamiento;
        EXIT WHEN NOT FOUND;
        RETURN NEXT;
    END LOOP;
    CLOSE cur_b;
END;
$$ LANGUAGE plpgsql;