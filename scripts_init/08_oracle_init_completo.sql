-- =========================================================================
-- SISTEMA DE GESTIÓN Y RECOLECCIÓN DE RESIDUOS SÓLIDOS - UMSA
-- SCRIPT 08: PROCEDIMIENTOS, CURSORES PIPELINED Y TRIGGERS (ORACLE XE 21C)
-- PUERTO DOCKER: 1521 | SERVICIO: FREEPDB1 (o XEPDB1)
-- =========================================================================

-- =========================================================================
-- TABLAS DE AUDITORÍA Y CONTROL (ALIMENTADAS EXCLUSIVAMENTE POR TRIGGERS)
-- =========================================================================

BEGIN
    EXECUTE IMMEDIATE 'DROP TABLE HISTORIAL_CONTENEDOR CASCADE CONSTRAINTS';
EXCEPTION WHEN OTHERS THEN NULL;
END;
/
CREATE TABLE HISTORIAL_CONTENEDOR (
    id_historial        NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_contenedor       NUMBER NOT NULL,
    id_ruta_anterior    NUMBER,
    id_ruta_nueva       NUMBER,
    estado_anterior     VARCHAR2(30),
    estado_nuevo        VARCHAR2(30),
    motivo              VARCHAR2(250),
    fecha_cambio        TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    usuario             VARCHAR2(50) DEFAULT USER
);
/

BEGIN
    EXECUTE IMMEDIATE 'DROP TABLE HISTORIAL_CAMBIO_SALARIO CASCADE CONSTRAINTS';
EXCEPTION WHEN OTHERS THEN NULL;
END;
/
CREATE TABLE HISTORIAL_CAMBIO_SALARIO (
    id                  NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    ci                  NUMBER NOT NULL,
    salario_anterior    NUMBER(10,2),
    salario_nuevo       NUMBER(10,2),
    fecha_cambio        TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    usuario             VARCHAR2(50) DEFAULT USER
);
/

-- =========================================================================
-- TIPOS DE OBJETOS PARA CURSORES PIPELINED
-- =========================================================================

CREATE OR REPLACE TYPE t_contenedor_tramo_rec AS OBJECT (
    id_contenedor NUMBER,
    ubicacion     VARCHAR2(255),
    capacidad     NUMBER,
    estado        VARCHAR2(50)
);
/
CREATE OR REPLACE TYPE t_contenedor_tramo_tab AS TABLE OF t_contenedor_tramo_rec;
/

CREATE OR REPLACE TYPE t_desgaste_contenedor_rec AS OBJECT (
    id_contenedor              NUMBER,
    id_ruta                    NUMBER,
    ubicacion                  VARCHAR2(255),
    estado                     VARCHAR2(50),
    capacidad                  NUMBER,
    total_recolecciones        NUMBER,
    volumen_procesado_lts      NUMBER,
    diagnostico_mantenimiento  VARCHAR2(100)
);
/
CREATE OR REPLACE TYPE t_desgaste_contenedor_tab AS TABLE OF t_desgaste_contenedor_rec;
/

CREATE OR REPLACE TYPE t_auditoria_flota_rec AS OBJECT (
    id_vehiculo              NUMBER,
    placa                    VARCHAR2(20),
    tipo                     VARCHAR2(80),
    modelo                   VARCHAR2(80),
    capacidad_tn             NUMBER(10,2),
    centro_base              VARCHAR2(100),
    estado_actual            VARCHAR2(50),
    rutas_cubiertas          NUMBER,
    total_servicios_vaciado  NUMBER
);
/
CREATE OR REPLACE TYPE t_auditoria_flota_tab AS TABLE OF t_auditoria_flota_rec;
/

CREATE OR REPLACE TYPE t_escalafon_rec AS OBJECT (
    ci                  NUMBER,
    empleado            VARCHAR2(150),
    rol                 VARCHAR2(30),
    fecha_ingreso       VARCHAR2(20),
    antiguedad_anios    NUMBER,
    salario_base        NUMBER(10,2),
    bono_antiguedad     NUMBER(10,2),
    salario_total       NUMBER(10,2),
    estado_licencia     VARCHAR2(30)
);
/
CREATE OR REPLACE TYPE t_escalafon_tab AS TABLE OF t_escalafon_rec;
/

CREATE OR REPLACE TYPE t_balance_insumo_rec AS OBJECT (
    id_insumo                   NUMBER,
    nombre                      VARCHAR2(150),
    stock_actual                NUMBER,
    total_entregas_registradas  NUMBER,
    unidades_despachadas        NUMBER,
    estado_inventario           VARCHAR2(50)
);
/
CREATE OR REPLACE TYPE t_balance_insumo_tab AS TABLE OF t_balance_insumo_rec;
/

CREATE OR REPLACE TYPE t_kardex_epp_rec AS OBJECT (
    total_unidades_recibidas  NUMBER,
    frecuencia_solicitudes    NUMBER,
    insumo_predominante       VARCHAR2(100),
    promedio_operarios_area   NUMBER(5,2),
    clasificacion_consumo     VARCHAR2(50)
);
/
CREATE OR REPLACE TYPE t_kardex_epp_tab AS TABLE OF t_kardex_epp_rec;
/

-- =========================================================================
-- MÓDULO 1: CENTRO DE DESPACHO Y TRAZABILIDAD GIS
-- =========================================================================

CREATE OR REPLACE FUNCTION fn_calcular_capacidad_ruta(p_id_ruta NUMBER)
RETURN NUMBER
IS
    v_capacidad NUMBER;
BEGIN
    SELECT NVL(SUM(capacidad), 0)
    INTO v_capacidad
    FROM CONTENEDOR
    WHERE id_ruta = p_id_ruta AND UPPER(estado) = 'BUENO';
    RETURN v_capacidad;
END;
/

CREATE OR REPLACE FUNCTION fn_contar_contenedores_ruta(p_id_ruta NUMBER)
RETURN NUMBER
IS
    v_total NUMBER;
BEGIN
    SELECT COUNT(*) INTO v_total FROM CONTENEDOR WHERE id_ruta = p_id_ruta;
    RETURN v_total;
END;
/

CREATE OR REPLACE FUNCTION fn_obtener_conductor_ruta(p_id_ruta NUMBER, p_fecha DATE)
RETURN VARCHAR2
IS
    v_conductor VARCHAR2(150);
BEGIN
    SELECT CONCAT(CONCAT(CONCAT(CONCAT(e.nombre, ' '), e.paterno), ' '), NVL(e.materno, ''))
    INTO v_conductor
    FROM ABARCA a
    INNER JOIN CONDUCE c ON a.id_vehiculo = c.id_vehiculo AND TRUNC(a.fecha) = TRUNC(c.fecha) AND a.turno = c.turno
    INNER JOIN EMPLEADO e ON c.ci = e.ci
    WHERE a.id_ruta = p_id_ruta AND TRUNC(a.fecha) = TRUNC(p_fecha)
    AND ROWNUM = 1;

    RETURN NVL(v_conductor, 'SIN CONDUCTOR ASIGNADO');
EXCEPTION WHEN NO_DATA_FOUND THEN
    RETURN 'SIN CONDUCTOR ASIGNADO';
END;
/

CREATE OR REPLACE PROCEDURE sp_consultar_trazabilidad_ruta(
    p_id_ruta IN NUMBER,
    p_fecha   IN DATE
)
IS
    cur SYS_REFCURSOR;
    v_desc VARCHAR2(250);
    v_placa VARCHAR2(20);
BEGIN
    SELECT descripcion INTO v_desc FROM RUTA WHERE id_ruta = p_id_ruta;

    BEGIN
        SELECT v.placa INTO v_placa
        FROM ABARCA a
        INNER JOIN VEHICULO v ON a.id_vehiculo = v.id_vehiculo
        WHERE a.id_ruta = p_id_ruta AND TRUNC(a.fecha) = TRUNC(p_fecha)
        AND ROWNUM = 1;
    EXCEPTION WHEN NO_DATA_FOUND THEN
        v_placa := 'SIN ASIGNAR';
    END;

    OPEN cur FOR
        SELECT 
            p_id_ruta AS id_ruta,
            v_desc AS nombre_ruta,
            NVL(v_placa, 'SIN ASIGNAR') AS placa_vehiculo,
            fn_obtener_conductor_ruta(p_id_ruta, p_fecha) AS conductor,
            fn_contar_contenedores_ruta(p_id_ruta) AS total_contenedores,
            fn_calcular_capacidad_ruta(p_id_ruta) AS capacidad_total_litros
        FROM DUAL;

    DBMS_SQL.RETURN_RESULT(cur);
END;
/

CREATE OR REPLACE FUNCTION cr_recorrer_contenedores_ruta(p_id_ruta NUMBER)
RETURN t_contenedor_tramo_tab PIPELINED
IS
    CURSOR cur_cont IS
        SELECT id_contenedor, ubicacion, capacidad, estado
        FROM CONTENEDOR
        WHERE id_ruta = p_id_ruta
        ORDER BY id_contenedor ASC;
BEGIN
    FOR r IN cur_cont LOOP
        PIPE ROW(t_contenedor_tramo_rec(r.id_contenedor, r.ubicacion, r.capacidad, r.estado));
    END LOOP;
    RETURN;
END;
/

-- =========================================================================
-- MÓDULO 2: GESTIÓN DE CONTENEDORES Y MANTENIMIENTO TÉCNICO
-- =========================================================================

CREATE OR REPLACE FUNCTION fn_total_recolecciones_contenedor(p_id_contenedor NUMBER, p_id_ruta NUMBER)
RETURN NUMBER
IS
    v_total NUMBER;
BEGIN
    SELECT COUNT(*) INTO v_total FROM ABARCA WHERE id_contenedor = p_id_contenedor AND id_ruta = p_id_ruta;
    RETURN v_total;
END;
/

CREATE OR REPLACE FUNCTION fn_diagnostico_operativo_contenedor(p_estado VARCHAR2, p_vaciados NUMBER)
RETURN VARCHAR2
IS
BEGIN
    IF UPPER(p_estado) = 'MALO' THEN RETURN 'BAJA Y REEMPLAZO URGENTE';
    ELSIF UPPER(p_estado) = 'EN REPARACION' THEN RETURN 'EN TALLER DE REPARACIÓN';
    ELSIF UPPER(p_estado) = 'REGULAR' OR p_vaciados > 30 THEN RETURN 'INSPECCIÓN PREVENTIVA (ALTO USO)';
    ELSE RETURN 'OPERATIVO NORMAL';
    END IF;
END;
/

CREATE OR REPLACE FUNCTION cr_reporte_desgaste_contenedores(
    p_id_ruta_filtro NUMBER,
    p_estado_filtro  VARCHAR2
)
RETURN t_desgaste_contenedor_tab PIPELINED
IS
    CURSOR cur_desgaste IS
        SELECT id_contenedor, id_ruta, ubicacion, estado, capacidad
        FROM CONTENEDOR
        WHERE (p_id_ruta_filtro IS NULL OR id_ruta = p_id_ruta_filtro)
          AND (p_estado_filtro IS NULL OR UPPER(estado) = UPPER(p_estado_filtro))
        ORDER BY id_ruta ASC, id_contenedor ASC;
    v_vaciados NUMBER;
BEGIN
    FOR r IN cur_desgaste LOOP
        v_vaciados := fn_total_recolecciones_contenedor(r.id_contenedor, r.id_ruta);
        PIPE ROW(t_desgaste_contenedor_rec(
            r.id_contenedor, r.id_ruta, r.ubicacion, r.estado, r.capacidad,
            v_vaciados,
            (r.capacidad * v_vaciados),
            fn_diagnostico_operativo_contenedor(r.estado, v_vaciados)
        ));
    END LOOP;
    RETURN;
END;
/

CREATE OR REPLACE PROCEDURE sp_actualizar_estado_contenedor(
    p_id_contenedor IN NUMBER,
    p_id_ruta       IN NUMBER,
    p_nuevo_estado  IN VARCHAR2
)
IS
BEGIN
    IF UPPER(p_nuevo_estado) NOT IN ('BUENO', 'REGULAR', 'MALO', 'EN REPARACION') THEN
        RAISE_APPLICATION_ERROR(-20001, 'Estado no permitido. Válidos: BUENO, REGULAR, MALO, EN REPARACION.');
    END IF;

    UPDATE CONTENEDOR
    SET estado = UPPER(p_nuevo_estado)
    WHERE id_contenedor = p_id_contenedor AND id_ruta = p_id_ruta;
END;
/

CREATE OR REPLACE TRIGGER tg_historial_estado_contenedor
AFTER UPDATE OF estado ON CONTENEDOR
FOR EACH ROW
WHEN (OLD.estado <> NEW.estado)
BEGIN
    INSERT INTO HISTORIAL_CONTENEDOR (
        id_contenedor, id_ruta_anterior, id_ruta_nueva,
        estado_anterior, estado_nuevo, motivo, usuario
    ) VALUES (
        :NEW.id_contenedor, :OLD.id_ruta, :NEW.id_ruta,
        :OLD.estado, :NEW.estado,
        'Cambio de situación operativa: ' || :OLD.estado || ' -> ' || :NEW.estado,
        USER
    );
END;
/

-- =========================================================================
-- MÓDULO 3: FLOTA AUTOMOTORA Y DISPONIBILIDAD
-- =========================================================================

CREATE OR REPLACE FUNCTION fn_verificar_disponibilidad_vehiculo(
    p_id_vehiculo NUMBER,
    p_fecha       DATE,
    p_turno       VARCHAR2
)
RETURN NUMBER
IS
    v_estado VARCHAR2(30);
    v_ocupado NUMBER;
    v_turno_norm VARCHAR2(20);
BEGIN
    SELECT UPPER(TRIM(estado)) INTO v_estado FROM VEHICULO WHERE id_vehiculo = p_id_vehiculo;
    IF v_estado IS NULL OR v_estado NOT IN ('OPERATIVO', 'DISPONIBLE') THEN
        RETURN 0;
    END IF;

    v_turno_norm := UPPER(TRIM(p_turno));
    IF v_turno_norm = 'MAÑANA' THEN v_turno_norm := 'MANANA'; END IF;

    SELECT COUNT(*) INTO v_ocupado
    FROM CONDUCE
    WHERE id_vehiculo = p_id_vehiculo 
      AND TRUNC(fecha) = TRUNC(p_fecha)
      AND (UPPER(turno) = v_turno_norm OR (v_turno_norm = 'MANANA' AND UPPER(turno) = 'MAÑANA'));

    IF v_ocupado = 0 THEN RETURN 1; END IF;
    RETURN 0;
EXCEPTION WHEN NO_DATA_FOUND THEN
    RETURN 0;
END;
/

CREATE OR REPLACE PROCEDURE sp_consultar_disponibilidad_vehiculo(
    p_id_vehiculo IN NUMBER,
    p_fecha       IN DATE,
    p_turno       IN VARCHAR2
)
IS
    cur SYS_REFCURSOR;
    v_placa VARCHAR2(20);
    v_estado VARCHAR2(30);
    v_centro VARCHAR2(100);
    v_disp NUMBER;
    v_diag VARCHAR2(150);
BEGIN
    SELECT v.placa, v.estado, NVL(cd.nombre, 'Planta Central')
    INTO v_placa, v_estado, v_centro
    FROM VEHICULO v
    LEFT JOIN CENTRO_DESTINO cd ON v.id_centro = cd.id_centro
    WHERE v.id_vehiculo = p_id_vehiculo;

    v_disp := fn_verificar_disponibilidad_vehiculo(p_id_vehiculo, p_fecha, p_turno);

    IF v_disp = 1 THEN
        v_diag := 'UNIDAD LIBRE Y APTA PARA DESPACHO';
    ELSIF UPPER(TRIM(v_estado)) NOT IN ('OPERATIVO', 'DISPONIBLE') THEN
        v_diag := 'NO DISPONIBLE: UNIDAD ' || v_estado;
    ELSE
        v_diag := 'NO DISPONIBLE: ASIGNADA PREVIAMENTE EN EL TURNO';
    END IF;

    OPEN cur FOR
        SELECT 
            p_id_vehiculo AS id_vehiculo,
            v_placa AS placa,
            v_estado AS estado_general,
            v_centro AS centro_base,
            CASE WHEN v_disp = 1 THEN 1 ELSE 0 END AS disponible_en_turno,
            v_diag AS diagnostico_disponibilidad
        FROM DUAL;

    DBMS_SQL.RETURN_RESULT(cur);
END;
/

CREATE OR REPLACE FUNCTION cr_auditoria_carga_trabajo_vehiculo(
    p_fecha_inicio DATE,
    p_fecha_fin    DATE
)
RETURN t_auditoria_flota_tab PIPELINED
IS
    CURSOR cur_flota IS
        SELECT 
            v.id_vehiculo, v.placa, v.tipo, v.modelo, v.capacidad,
            NVL(cd.nombre, 'Planta Central') AS centro_base, v.estado
        FROM VEHICULO v
        LEFT JOIN CENTRO_DESTINO cd ON v.id_centro = cd.id_centro
        ORDER BY v.id_vehiculo ASC;
    v_rutas NUMBER;
    v_servicios NUMBER;
BEGIN
    FOR r IN cur_flota LOOP
        SELECT COUNT(DISTINCT id_ruta), COUNT(*)
        INTO v_rutas, v_servicios
        FROM ABARCA
        WHERE id_vehiculo = r.id_vehiculo 
          AND TRUNC(fecha) BETWEEN TRUNC(p_fecha_inicio) AND TRUNC(p_fecha_fin);

        PIPE ROW(t_auditoria_flota_rec(
            r.id_vehiculo, r.placa, r.tipo, r.modelo, r.capacidad,
            r.centro_base, r.estado, v_rutas, v_servicios
        ));
    END LOOP;
    RETURN;
END;
/

-- =========================================================================
-- MÓDULO 4: PERSONAL, ESCALAFÓN Y AUDITORÍA SALARIAL
-- =========================================================================

CREATE OR REPLACE FUNCTION antiguedad_empleado(p_ci NUMBER)
RETURN NUMBER
IS
    v_ingreso DATE;
BEGIN
    SELECT fecha_ingreso INTO v_ingreso FROM EMPLEADO WHERE ci = p_ci;
    RETURN TRUNC(MONTHS_BETWEEN(SYSDATE, v_ingreso) / 12);
EXCEPTION WHEN NO_DATA_FOUND THEN
    RETURN 0;
END;
/

CREATE OR REPLACE FUNCTION fn_evaluar_licencia_conductor(p_ci NUMBER)
RETURN VARCHAR2
IS
    v_venc DATE;
BEGIN
    SELECT vencimiento_licencia INTO v_venc FROM CONDUCTOR WHERE ci = p_ci;
    IF v_venc < TRUNC(SYSDATE) THEN RETURN 'VENCIDA';
    ELSIF v_venc <= TRUNC(SYSDATE) + 30 THEN RETURN 'PROXIMA A VENCER';
    ELSE RETURN 'VIGENTE';
    END IF;
EXCEPTION WHEN NO_DATA_FOUND THEN
    RETURN 'NO APLICA';
END;
/

CREATE OR REPLACE FUNCTION fn_bono_antiguedad_estimado(p_ci NUMBER)
RETURN NUMBER
IS
    v_anios NUMBER;
    v_salario NUMBER(10,2);
    v_porcentaje NUMBER(4,2) := 0.00;
BEGIN
    SELECT antiguedad_empleado(p_ci), salario
    INTO v_anios, v_salario
    FROM EMPLEADO WHERE ci = p_ci;

    IF v_anios >= 11 THEN v_porcentaje := 0.26;
    ELSIF v_anios >= 8 THEN v_porcentaje := 0.18;
    ELSIF v_anios >= 5 THEN v_porcentaje := 0.11;
    ELSIF v_anios >= 2 THEN v_porcentaje := 0.05;
    END IF;

    RETURN ROUND(v_salario * v_porcentaje, 2);
END;
/

CREATE OR REPLACE FUNCTION cr_reporte_escalafon_personal(p_tipo_filtro VARCHAR2)
RETURN t_escalafon_tab PIPELINED
IS
    CURSOR cur_emp IS
        SELECT 
            e.ci,
            CONCAT(CONCAT(CONCAT(CONCAT(e.nombre, ' '), e.paterno), ' '), NVL(e.materno, '')) AS nom,
            e.fecha_ingreso,
            e.salario,
            CASE 
                WHEN c.ci IS NOT NULL THEN 'CONDUCTOR'
                WHEN a.ci IS NOT NULL THEN 'AYUDANTE'
                WHEN l.ci IS NOT NULL THEN 'LIMPIADOR'
                ELSE 'ADMINISTRATIVO'
            END AS rol_emp
        FROM EMPLEADO e
        LEFT JOIN CONDUCTOR c ON e.ci = c.ci
        LEFT JOIN AYUDANTE a   ON e.ci = a.ci
        LEFT JOIN LIMPIADOR l  ON e.ci = l.ci
        ORDER BY e.paterno ASC, e.materno ASC;
BEGIN
    FOR r IN cur_emp LOOP
        IF (p_tipo_filtro IS NULL OR p_tipo_filtro = 'TODOS' OR r.rol_emp = p_tipo_filtro) THEN
            PIPE ROW(t_escalafon_rec(
                r.ci,
                r.nom,
                r.rol_emp,
                TO_CHAR(r.fecha_ingreso, 'DD/MM/YYYY'),
                antiguedad_empleado(r.ci),
                r.salario,
                fn_bono_antiguedad_estimado(r.ci),
                (r.salario + fn_bono_antiguedad_estimado(r.ci)),
                fn_evaluar_licencia_conductor(r.ci)
            ));
        END IF;
    END LOOP;
    RETURN;
END;
/

CREATE OR REPLACE PROCEDURE sp_actualizar_salario_empleado(
    p_ci            IN NUMBER,
    p_nuevo_salario IN NUMBER
)
IS
BEGIN
    IF p_nuevo_salario < 3300.00 THEN
        RAISE_APPLICATION_ERROR(-20002, 'El salario no puede ser menor al mínimo de Bs. 3,300.00');
    END IF;

    UPDATE EMPLEADO
    SET salario = p_nuevo_salario
    WHERE ci = p_ci;
END;
/

CREATE OR REPLACE TRIGGER tg_historial_cambio_salario
AFTER UPDATE OF salario ON EMPLEADO
FOR EACH ROW
WHEN (OLD.salario <> NEW.salario)
BEGIN
    INSERT INTO HISTORIAL_CAMBIO_SALARIO (ci, salario_anterior, salario_nuevo, usuario)
    VALUES (:NEW.ci, :OLD.salario, :NEW.salario, USER);
END;
/

-- =========================================================================
-- MÓDULO 5: ALMACENES, KARDEX Y CONTROL DE INVENTARIO
-- =========================================================================

CREATE OR REPLACE FUNCTION fn_auditoria_consumo_insumos_empleado(
    p_ci   NUMBER,
    p_anio NUMBER
)
RETURN t_kardex_epp_tab PIPELINED
IS
    v_total NUMBER := 0;
    v_freq NUMBER := 0;
    v_insumo_top VARCHAR2(100) := 'SIN REGISTRO';
    v_promedio NUMBER(5,2) := 15.50;
    v_clasificacion VARCHAR2(50);
BEGIN
    SELECT NVL(SUM(cantidad), 0), COUNT(*)
    INTO v_total, v_freq
    FROM ENTREGA
    WHERE ci = p_ci AND EXTRACT(YEAR FROM fecha) = p_anio;

    BEGIN
        SELECT i.nombre
        INTO v_insumo_top
        FROM ENTREGA e
        INNER JOIN INSUMO i ON e.id_insumo = i.id_insumo
        WHERE e.ci = p_ci AND EXTRACT(YEAR FROM e.fecha) = p_anio
        GROUP BY i.nombre
        ORDER BY SUM(e.cantidad) DESC
        FETCH FIRST 1 ROWS ONLY;
    EXCEPTION WHEN NO_DATA_FOUND THEN
        v_insumo_top := 'SIN REGISTRO';
    END;

    IF v_total > (v_promedio * 1.5) THEN
        v_clasificacion := 'SOBRECONSUMO';
    ELSE
        v_clasificacion := 'CONSUMO ESTÁNDAR';
    END IF;

    PIPE ROW(t_kardex_epp_rec(v_total, v_freq, v_insumo_top, v_promedio, v_clasificacion));
    RETURN;
END;
/

CREATE OR REPLACE FUNCTION fn_clasificacion_stock_insumo(p_cantidad NUMBER)
RETURN VARCHAR2
IS
BEGIN
    IF p_cantidad < 150 THEN RETURN 'CRÍTICO / REABASTECER';
    ELSIF p_cantidad < 400 THEN RETURN 'ALERTA MEDIA';
    ELSE RETURN 'ABASTECIDO NORMAL';
    END IF;
END;
/

CREATE OR REPLACE FUNCTION cr_balance_general_insumos(p_categoria_filtro VARCHAR2)
RETURN t_balance_insumo_tab PIPELINED
IS
    CURSOR cur_ins IS
        SELECT id_insumo, nombre, cantidad FROM INSUMO ORDER BY id_insumo ASC;
    v_entregas NUMBER;
    v_despachos NUMBER;
BEGIN
    FOR r IN cur_ins LOOP
        SELECT COUNT(*), NVL(SUM(cantidad), 0)
        INTO v_entregas, v_despachos
        FROM ENTREGA WHERE id_insumo = r.id_insumo;

        PIPE ROW(t_balance_insumo_rec(
            r.id_insumo, r.nombre, r.cantidad, v_entregas, v_despachos,
            fn_clasificacion_stock_insumo(r.cantidad)
        ));
    END LOOP;
    RETURN;
END;
/

CREATE OR REPLACE TRIGGER tg_control_y_descuento_stock_insumo
BEFORE INSERT ON ENTREGA
FOR EACH ROW
DECLARE
    v_stock NUMBER;
BEGIN
    SELECT cantidad INTO v_stock
    FROM INSUMO
    WHERE id_insumo = :NEW.id_insumo
    FOR UPDATE;

    IF v_stock < :NEW.cantidad THEN
        RAISE_APPLICATION_ERROR(-20003, 'Stock insuficiente para el insumo solicitado. No se puede completar el despacho.');
    END IF;

    -- El Trigger descuenta automáticamente en INSUMO
    UPDATE INSUMO
    SET cantidad = cantidad - :NEW.cantidad
    WHERE id_insumo = :NEW.id_insumo;
END;
/