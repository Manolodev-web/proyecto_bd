-- =========================================================================
-- SISTEMA DE GESTIÓN Y RECOLECCIÓN DE RESIDUOS SÓLIDOS - UMSA
-- SCRIPT 06: PROCEDIMIENTOS, CURSORES Y TRIGGERS (MYSQL 8.0)
-- USUARIO: grupo4_recoleccion (SIN REQUERIMIENTO DE SUPER PRIVILEGES)
-- =========================================================================

USE bd_recoleccion;

DROP TABLE IF EXISTS HISTORIAL_CONTENEDOR;
CREATE TABLE HISTORIAL_CONTENEDOR (
    id_historial        INT AUTO_INCREMENT PRIMARY KEY,
    id_contenedor       INT NOT NULL,
    id_ruta_anterior    INT,
    id_ruta_nueva       INT,
    estado_anterior     VARCHAR(30),
    estado_nuevo        VARCHAR(30),
    motivo              VARCHAR(250),
    fecha_cambio        TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    usuario             VARCHAR(50) DEFAULT (CURRENT_USER())
);

DROP TABLE IF EXISTS HISTORIAL_CAMBIO_SALARIO;
CREATE TABLE HISTORIAL_CAMBIO_SALARIO (
    id                  INT AUTO_INCREMENT PRIMARY KEY,
    ci                  INT NOT NULL,
    salario_anterior    DECIMAL(10,2),
    salario_nuevo       DECIMAL(10,2),
    fecha_cambio        TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    usuario             VARCHAR(50) DEFAULT (CURRENT_USER())
);

DELIMITER $$

-- =========================================================================
-- MÓDULO 1: CENTRO DE DESPACHO Y TRAZABILIDAD GIS
-- =========================================================================

DROP PROCEDURE IF EXISTS sp_consultar_trazabilidad_ruta$$
CREATE PROCEDURE sp_consultar_trazabilidad_ruta(
    IN p_id_ruta INT,
    IN p_fecha   DATE
)
BEGIN
    DECLARE v_desc VARCHAR(250);
    DECLARE v_placa VARCHAR(20);
    DECLARE v_conductor VARCHAR(150);
    DECLARE v_total_cont INT DEFAULT 0;
    DECLARE v_capacidad_total INT DEFAULT 0;

    SELECT descripcion INTO v_desc FROM RUTA WHERE id_ruta = p_id_ruta;
    IF v_desc IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'La ruta solicitada no existe en el catálogo.';
    END IF;

    SELECT v.placa INTO v_placa
    FROM ABARCA a
    INNER JOIN VEHICULO v ON a.id_vehiculo = v.id_vehiculo
    WHERE a.id_ruta = p_id_ruta AND a.fecha = p_fecha
    LIMIT 1;

    SELECT CONCAT(e.nombre, ' ', e.paterno, ' ', COALESCE(e.materno, ''))
    INTO v_conductor
    FROM ABARCA a
    INNER JOIN CONDUCE c ON a.id_vehiculo = c.id_vehiculo AND a.fecha = c.fecha AND a.turno = c.turno
    INNER JOIN EMPLEADO e ON c.ci = e.ci
    WHERE a.id_ruta = p_id_ruta AND a.fecha = p_fecha
    LIMIT 1;

    SELECT COUNT(*), COALESCE(SUM(CASE WHEN UPPER(estado) = 'BUENO' THEN capacidad ELSE 0 END), 0)
    INTO v_total_cont, v_capacidad_total
    FROM CONTENEDOR
    WHERE id_ruta = p_id_ruta;

    SELECT 
        p_id_ruta AS id_ruta,
        v_desc AS nombre_ruta,
        COALESCE(v_placa, 'SIN ASIGNAR') AS placa_vehiculo,
        COALESCE(v_conductor, 'SIN CONDUCTOR ASIGNADO') AS conductor,
        v_total_cont AS total_contenedores,
        v_capacidad_total AS capacidad_total_litros;
END$$

DROP PROCEDURE IF EXISTS cr_recorrer_contenedores_ruta$$
CREATE PROCEDURE cr_recorrer_contenedores_ruta(IN p_id_ruta INT)
BEGIN
    DECLARE done INT DEFAULT FALSE;
    DECLARE v_id INT;
    DECLARE v_ubicacion VARCHAR(255);
    DECLARE v_capacidad INT;
    DECLARE v_estado VARCHAR(50);

    DECLARE cur_cont CURSOR FOR
        SELECT id_contenedor, ubicacion, capacidad, estado
        FROM CONTENEDOR
        WHERE id_ruta = p_id_ruta
        ORDER BY id_contenedor ASC;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET done = TRUE;

    DROP TEMPORARY TABLE IF EXISTS tmp_contenedores_ruta;
    CREATE TEMPORARY TABLE tmp_contenedores_ruta (
        id_contenedor INT,
        ubicacion VARCHAR(255),
        capacidad INT,
        estado VARCHAR(50)
    );

    OPEN cur_cont;
    read_loop: LOOP
        FETCH cur_cont INTO v_id, v_ubicacion, v_capacidad, v_estado;
        IF done THEN
            LEAVE read_loop;
        END IF;
        INSERT INTO tmp_contenedores_ruta VALUES (v_id, v_ubicacion, v_capacidad, v_estado);
    END LOOP;
    CLOSE cur_cont;

    SELECT * FROM tmp_contenedores_ruta;
    DROP TEMPORARY TABLE tmp_contenedores_ruta;
END$$

-- =========================================================================
-- MÓDULO 2: GESTIÓN DE CONTENEDORES Y MANTENIMIENTO TÉCNICO
-- =========================================================================

DROP PROCEDURE IF EXISTS cr_reporte_desgaste_contenedores$$
CREATE PROCEDURE cr_reporte_desgaste_contenedores(
    IN p_id_ruta_filtro INT,
    IN p_estado_filtro  VARCHAR(30)
)
BEGIN
    DECLARE done INT DEFAULT FALSE;
    DECLARE v_id INT;
    DECLARE v_ruta INT;
    DECLARE v_ubicacion VARCHAR(255);
    DECLARE v_estado VARCHAR(50);
    DECLARE v_capacidad INT;
    DECLARE v_vaciados INT;
    DECLARE v_diag VARCHAR(100);

    DECLARE cur_desgaste CURSOR FOR
        SELECT id_contenedor, id_ruta, ubicacion, estado, capacidad
        FROM CONTENEDOR
        WHERE (p_id_ruta_filtro IS NULL OR id_ruta = p_id_ruta_filtro)
          AND (p_estado_filtro IS NULL OR UPPER(estado) = UPPER(p_estado_filtro))
        ORDER BY id_ruta ASC, id_contenedor ASC;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET done = TRUE;

    DROP TEMPORARY TABLE IF EXISTS tmp_desgaste_contenedores;
    CREATE TEMPORARY TABLE tmp_desgaste_contenedores (
        id_contenedor INT,
        id_ruta INT,
        ubicacion VARCHAR(255),
        estado VARCHAR(50),
        capacidad INT,
        total_recolecciones INT,
        volumen_procesado_lts BIGINT,
        diagnostico_mantenimiento VARCHAR(100)
    );

    OPEN cur_desgaste;
    read_loop: LOOP
        FETCH cur_desgaste INTO v_id, v_ruta, v_ubicacion, v_estado, v_capacidad;
        IF done THEN
            LEAVE read_loop;
        END IF;

        SELECT COUNT(*) INTO v_vaciados 
        FROM ABARCA 
        WHERE id_contenedor = v_id AND id_ruta = v_ruta;

        IF UPPER(v_estado) = 'MALO' THEN
            SET v_diag = 'BAJA Y REEMPLAZO URGENTE';
        ELSEIF UPPER(v_estado) = 'EN REPARACION' THEN
            SET v_diag = 'EN TALLER DE REPARACIÓN';
        ELSEIF UPPER(v_estado) = 'REGULAR' OR v_vaciados > 30 THEN
            SET v_diag = 'INSPECCIÓN PREVENTIVA (ALTO USO)';
        ELSE
            SET v_diag = 'OPERATIVO NORMAL';
        END IF;

        INSERT INTO tmp_desgaste_contenedores VALUES (
            v_id, v_ruta, v_ubicacion, v_estado, v_capacidad,
            v_vaciados,
            (CAST(v_capacidad AS SIGNED) * v_vaciados),
            v_diag
        );
    END LOOP;
    CLOSE cur_desgaste;

    SELECT * FROM tmp_desgaste_contenedores;
    DROP TEMPORARY TABLE tmp_desgaste_contenedores;
END$$

DROP PROCEDURE IF EXISTS sp_actualizar_estado_contenedor$$
CREATE PROCEDURE sp_actualizar_estado_contenedor(
    IN p_id_contenedor INT,
    IN p_id_ruta       INT,
    IN p_nuevo_estado  VARCHAR(30)
)
BEGIN
    IF UPPER(p_nuevo_estado) NOT IN ('BUENO', 'REGULAR', 'MALO', 'EN REPARACION') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Estado no permitido. Válidos: BUENO, REGULAR, MALO, EN REPARACION.';
    END IF;

    UPDATE CONTENEDOR
    SET estado = UPPER(p_nuevo_estado)
    WHERE id_contenedor = p_id_contenedor AND id_ruta = p_id_ruta;
END$$

DROP TRIGGER IF EXISTS tg_historial_estado_contenedor$$
CREATE TRIGGER tg_historial_estado_contenedor
AFTER UPDATE ON CONTENEDOR
FOR EACH ROW
BEGIN
    IF OLD.estado != NEW.estado THEN
        INSERT INTO HISTORIAL_CONTENEDOR (
            id_contenedor, id_ruta_anterior, id_ruta_nueva,
            estado_anterior, estado_nuevo, motivo, usuario
        ) VALUES (
            NEW.id_contenedor, OLD.id_ruta, NEW.id_ruta,
            OLD.estado, NEW.estado,
            CONCAT('Cambio de situación operativa: ', OLD.estado, ' -> ', NEW.estado),
            CURRENT_USER()
        );
    END IF;
END$$

-- =========================================================================
-- MÓDULO 3: FLOTA AUTOMOTORA Y DISPONIBILIDAD
-- =========================================================================

DROP PROCEDURE IF EXISTS sp_consultar_disponibilidad_vehiculo$$
CREATE PROCEDURE sp_consultar_disponibilidad_vehiculo(
    IN p_id_vehiculo INT,
    IN p_fecha       DATE,
    IN p_turno       VARCHAR(20)
)
BEGIN
    DECLARE v_placa VARCHAR(20);
    DECLARE v_estado VARCHAR(30);
    DECLARE v_centro VARCHAR(100);
    DECLARE v_disp BOOLEAN DEFAULT FALSE;
    DECLARE v_diag VARCHAR(150);
    DECLARE v_ocupado INT DEFAULT 0;
    DECLARE v_turno_norm VARCHAR(20);

    SELECT v.placa, v.estado, COALESCE(cd.nombre, 'Planta Central')
    INTO v_placa, v_estado, v_centro
    FROM VEHICULO v
    LEFT JOIN CENTRO_DESTINO cd ON v.id_centro = cd.id_centro
    WHERE v.id_vehiculo = p_id_vehiculo;

    IF v_placa IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El vehículo solicitado no existe en el catálogo.';
    END IF;

    SET v_turno_norm = UPPER(TRIM(p_turno));
    IF v_turno_norm = 'MAÑANA' THEN SET v_turno_norm = 'MANANA'; END IF;

    IF UPPER(TRIM(v_estado)) IN ('OPERATIVO', 'DISPONIBLE') THEN
        SELECT COUNT(*) INTO v_ocupado
        FROM CONDUCE
        WHERE id_vehiculo = p_id_vehiculo 
          AND fecha = p_fecha
          AND (UPPER(turno) = v_turno_norm OR (v_turno_norm = 'MANANA' AND UPPER(turno) = 'MAÑANA'));
        
        IF v_ocupado = 0 THEN
            SET v_disp = TRUE;
        END IF;
    END IF;

    IF v_disp THEN
        SET v_diag = 'UNIDAD LIBRE Y APTA PARA DESPACHO';
    ELSEIF UPPER(TRIM(v_estado)) NOT IN ('OPERATIVO', 'DISPONIBLE') THEN
        SET v_diag = CONCAT('NO DISPONIBLE: UNIDAD ', v_estado);
    ELSE
        SET v_diag = 'NO DISPONIBLE: ASIGNADA PREVIAMENTE EN EL TURNO';
    END IF;

    SELECT 
        p_id_vehiculo AS id_vehiculo,
        v_placa AS placa,
        v_estado AS estado_general,
        v_centro AS centro_base,
        v_disp AS disponible_en_turno,
        v_diag AS diagnostico_disponibilidad;
END$$

DROP PROCEDURE IF EXISTS cr_auditoria_carga_trabajo_vehiculo$$
CREATE PROCEDURE cr_auditoria_carga_trabajo_vehiculo(
    IN p_fecha_inicio DATE,
    IN p_fecha_fin    DATE
)
BEGIN
    DECLARE done INT DEFAULT FALSE;
    DECLARE v_id INT;
    DECLARE v_placa VARCHAR(20);
    DECLARE v_tipo VARCHAR(80);
    DECLARE v_modelo VARCHAR(80);
    DECLARE v_capacidad DECIMAL(10,2);
    DECLARE v_centro VARCHAR(100);
    DECLARE v_estado VARCHAR(50);
    DECLARE v_rutas BIGINT;
    DECLARE v_servicios BIGINT;

    DECLARE cur_flota CURSOR FOR
        SELECT 
            v.id_vehiculo, v.placa, v.tipo, v.modelo, v.capacidad,
            COALESCE(cd.nombre, 'Planta Central'), v.estado
        FROM VEHICULO v
        LEFT JOIN CENTRO_DESTINO cd ON v.id_centro = cd.id_centro
        ORDER BY v.id_vehiculo ASC;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET done = TRUE;

    DROP TEMPORARY TABLE IF EXISTS tmp_auditoria_flota;
    CREATE TEMPORARY TABLE tmp_auditoria_flota (
        id_vehiculo INT,
        placa VARCHAR(20),
        tipo VARCHAR(80),
        modelo VARCHAR(80),
        capacidad_tn DECIMAL(10,2),
        centro_base VARCHAR(100),
        estado_actual VARCHAR(50),
        rutas_cubiertas BIGINT,
        total_servicios_vaciado BIGINT
    );

    OPEN cur_flota;
    read_loop: LOOP
        FETCH cur_flota INTO v_id, v_placa, v_tipo, v_modelo, v_capacidad, v_centro, v_estado;
        IF done THEN
            LEAVE read_loop;
        END IF;

        SELECT COUNT(DISTINCT id_ruta), COUNT(*)
        INTO v_rutas, v_servicios
        FROM ABARCA
        WHERE id_vehiculo = v_id AND fecha BETWEEN p_fecha_inicio AND p_fecha_fin;

        INSERT INTO tmp_auditoria_flota VALUES (
            v_id, v_placa, v_tipo, v_modelo, v_capacidad,
            v_centro, v_estado, v_rutas, v_servicios
        );
    END LOOP;
    CLOSE cur_flota;

    SELECT * FROM tmp_auditoria_flota;
    DROP TEMPORARY TABLE tmp_auditoria_flota;
END$$

-- =========================================================================
-- MÓDULO 4: PERSONAL, ESCALAFÓN Y AUDITORÍA SALARIAL
-- =========================================================================

DROP PROCEDURE IF EXISTS cr_reporte_escalafon_personal$$
CREATE PROCEDURE cr_reporte_escalafon_personal(IN p_tipo_filtro VARCHAR(30))
BEGIN
    DECLARE done INT DEFAULT FALSE;
    DECLARE v_ci INT;
    DECLARE v_nombre VARCHAR(150);
    DECLARE v_fecha_ingreso DATE;
    DECLARE v_salario DECIMAL(10,2);
    DECLARE v_rol VARCHAR(30);
    DECLARE v_venc DATE;
    DECLARE v_anios INT;
    DECLARE v_porc DECIMAL(4,2);
    DECLARE v_bono DECIMAL(10,2);
    DECLARE v_lic VARCHAR(30);

    DECLARE cur_emp CURSOR FOR
        SELECT 
            e.ci,
            CONCAT(e.nombre, ' ', e.paterno, ' ', COALESCE(e.materno, '')),
            e.fecha_ingreso,
            e.salario,
            CASE 
                WHEN c.ci IS NOT NULL THEN 'CONDUCTOR'
                WHEN a.ci IS NOT NULL THEN 'AYUDANTE'
                WHEN l.ci IS NOT NULL THEN 'LIMPIADOR'
                ELSE 'ADMINISTRATIVO'
            END,
            c.vencimiento_licencia
        FROM EMPLEADO e
        LEFT JOIN CONDUCTOR c ON e.ci = c.ci
        LEFT JOIN AYUDANTE a   ON e.ci = a.ci
        LEFT JOIN LIMPIADOR l  ON e.ci = l.ci
        ORDER BY e.paterno ASC, e.materno ASC;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET done = TRUE;

    DROP TEMPORARY TABLE IF EXISTS tmp_escalafon;
    CREATE TEMPORARY TABLE tmp_escalafon (
        ci INT,
        empleado VARCHAR(150),
        rol VARCHAR(30),
        fecha_ingreso VARCHAR(20),
        antiguedad_anios INT,
        salario_base DECIMAL(10,2),
        bono_antiguedad DECIMAL(10,2),
        salario_total DECIMAL(10,2),
        estado_licencia VARCHAR(30)
    );

    OPEN cur_emp;
    read_loop: LOOP
        FETCH cur_emp INTO v_ci, v_nombre, v_fecha_ingreso, v_salario, v_rol, v_venc;
        IF done THEN
            LEAVE read_loop;
        END IF;

        IF (p_tipo_filtro IS NULL OR p_tipo_filtro = 'TODOS' OR v_rol = p_tipo_filtro) THEN
            SET v_anios = TIMESTAMPDIFF(YEAR, v_fecha_ingreso, CURDATE());
            IF v_anios >= 11 THEN SET v_porc = 0.26;
            ELSEIF v_anios >= 8 THEN SET v_porc = 0.18;
            ELSEIF v_anios >= 5 THEN SET v_porc = 0.11;
            ELSEIF v_anios >= 2 THEN SET v_porc = 0.05;
            ELSE SET v_porc = 0.00;
            END IF;
            SET v_bono = ROUND(v_salario * v_porc, 2);

            IF v_rol != 'CONDUCTOR' OR v_venc IS NULL THEN
                SET v_lic = 'NO APLICA';
            ELSEIF v_venc < CURDATE() THEN
                SET v_lic = 'VENCIDA';
            ELSEIF v_venc <= DATE_ADD(CURDATE(), INTERVAL 30 DAY) THEN
                SET v_lic = 'PROXIMA A VENCER';
            ELSE
                SET v_lic = 'VIGENTE';
            END IF;

            INSERT INTO tmp_escalafon VALUES (
                v_ci,
                v_nombre,
                v_rol,
                DATE_FORMAT(v_fecha_ingreso, '%d/%m/%Y'),
                v_anios,
                v_salario,
                v_bono,
                (v_salario + v_bono),
                v_lic
            );
        END IF;
    END LOOP;
    CLOSE cur_emp;

    SELECT * FROM tmp_escalafon;
    DROP TEMPORARY TABLE tmp_escalafon;
END$$

DROP PROCEDURE IF EXISTS sp_actualizar_salario_empleado$$
CREATE PROCEDURE sp_actualizar_salario_empleado(
    IN p_ci            INT,
    IN p_nuevo_salario DECIMAL(10,2)
)
BEGIN
    IF p_nuevo_salario < 3300.00 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El salario no puede ser menor al mínimo de Bs. 3,300.00';
    END IF;

    UPDATE EMPLEADO
    SET salario = p_nuevo_salario
    WHERE ci = p_ci;
END$$

DROP TRIGGER IF EXISTS tg_historial_cambio_salario$$
CREATE TRIGGER tg_historial_cambio_salario
AFTER UPDATE ON EMPLEADO
FOR EACH ROW
BEGIN
    IF OLD.salario != NEW.salario THEN
        INSERT INTO HISTORIAL_CAMBIO_SALARIO (
            ci, salario_anterior, salario_nuevo, usuario
        ) VALUES (
            NEW.ci, OLD.salario, NEW.salario, CURRENT_USER()
        );
    END IF;
END$$

-- =========================================================================
-- MÓDULO 5: ALMACENES, KARDEX Y CONTROL DE INVENTARIO
-- =========================================================================

DROP PROCEDURE IF EXISTS fn_auditoria_consumo_insumos_empleado$$
CREATE PROCEDURE fn_auditoria_consumo_insumos_empleado(
    IN p_ci   INT,
    IN p_anio INT
)
BEGIN
    DECLARE v_total BIGINT DEFAULT 0;
    DECLARE v_freq BIGINT DEFAULT 0;
    DECLARE v_insumo_top VARCHAR(100) DEFAULT 'SIN REGISTRO';
    DECLARE v_promedio DECIMAL(5,2) DEFAULT 15.50;

    SELECT COALESCE(SUM(cantidad), 0), COUNT(*)
    INTO v_total, v_freq
    FROM ENTREGA
    WHERE ci = p_ci AND YEAR(fecha) = p_anio;

    SELECT i.nombre
    INTO v_insumo_top
    FROM ENTREGA e
    INNER JOIN INSUMO i ON e.id_insumo = i.id_insumo
    WHERE e.ci = p_ci AND YEAR(e.fecha) = p_anio
    GROUP BY i.nombre
    ORDER BY SUM(e.cantidad) DESC
    LIMIT 1;

    SELECT 
        v_total AS total_unidades_recibidas,
        v_freq AS frecuencia_solicitudes,
        COALESCE(v_insumo_top, 'SIN REGISTRO') AS insumo_predominante,
        v_promedio AS promedio_operarios_area,
        CASE 
            WHEN v_total > (v_promedio * 1.5) THEN 'SOBRECONSUMO' 
            ELSE 'CONSUMO ESTÁNDAR' 
        END AS clasificacion_consumo;
END$$

DROP PROCEDURE IF EXISTS cr_balance_general_insumos$$
CREATE PROCEDURE cr_balance_general_insumos(IN p_categoria_filtro VARCHAR(50))
BEGIN
    DECLARE done INT DEFAULT FALSE;
    DECLARE v_id INT;
    DECLARE v_nombre VARCHAR(150);
    DECLARE v_stock INT;
    DECLARE v_entregas BIGINT;
    DECLARE v_despachos BIGINT;
    DECLARE v_est VARCHAR(50);

    DECLARE cur_ins CURSOR FOR
        SELECT id_insumo, nombre, cantidad FROM INSUMO ORDER BY id_insumo ASC;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET done = TRUE;

    DROP TEMPORARY TABLE IF EXISTS tmp_balance_insumos;
    CREATE TEMPORARY TABLE tmp_balance_insumos (
        id_insumo INT,
        nombre VARCHAR(150),
        stock_actual INT,
        total_entregas_registradas BIGINT,
        unidades_despachadas BIGINT,
        estado_inventario VARCHAR(50)
    );

    OPEN cur_ins;
    read_loop: LOOP
        FETCH cur_ins INTO v_id, v_nombre, v_stock;
        IF done THEN
            LEAVE read_loop;
        END IF;

        SELECT COUNT(*), COALESCE(SUM(cantidad), 0)
        INTO v_entregas, v_despachos
        FROM ENTREGA WHERE id_insumo = v_id;

        IF v_stock < 150 THEN SET v_est = 'CRÍTICO / REABASTECER';
        ELSEIF v_stock < 400 THEN SET v_est = 'ALERTA MEDIA';
        ELSE SET v_est = 'ABASTECIDO NORMAL';
        END IF;

        INSERT INTO tmp_balance_insumos VALUES (
            v_id, v_nombre, v_stock, v_entregas, v_despachos, v_est
        );
    END LOOP;
    CLOSE cur_ins;

    SELECT * FROM tmp_balance_insumos;
    DROP TEMPORARY TABLE tmp_balance_insumos;
END$$

DROP TRIGGER IF EXISTS tg_control_y_descuento_stock_insumo$$
CREATE TRIGGER tg_control_y_descuento_stock_insumo
BEFORE INSERT ON ENTREGA
FOR EACH ROW
BEGIN
    DECLARE v_stock_disponible INT;

    SELECT cantidad INTO v_stock_disponible
    FROM INSUMO
    WHERE id_insumo = NEW.id_insumo;

    IF v_stock_disponible < NEW.cantidad THEN
        SIGNAL SQLSTATE '45000' 
        SET MESSAGE_TEXT = 'Stock insuficiente para el insumo solicitado. No se puede completar el despacho.';
    END IF;

    UPDATE INSUMO
    SET cantidad = cantidad - NEW.cantidad
    WHERE id_insumo = NEW.id_insumo;
END$$

DELIMITER ;