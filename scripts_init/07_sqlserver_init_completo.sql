-- =========================================================================
-- SISTEMA DE GESTIÓN Y RECOLECCIÓN DE RESIDUOS SÓLIDOS - UMSA
-- SCRIPT 07: PROCEDIMIENTOS, CURSORES Y TRIGGERS (SQL SERVER 2022)
-- PUERTO DOCKER: 1433 | BASE DE DATOS: bd_recoleccion
-- =========================================================================

USE bd_recoleccion;
GO

-- =========================================================================
-- TABLAS DE AUDITORÍA Y CONTROL (ALIMENTADAS EXCLUSIVAMENTE POR TRIGGERS)
-- =========================================================================

IF OBJECT_ID('dbo.HISTORIAL_CONTENEDOR', 'U') IS NOT NULL DROP TABLE dbo.HISTORIAL_CONTENEDOR;
CREATE TABLE dbo.HISTORIAL_CONTENEDOR (
    id_historial        INT IDENTITY(1,1) PRIMARY KEY,
    id_contenedor       INT NOT NULL,
    id_ruta_anterior    INT,
    id_ruta_nueva       INT,
    estado_anterior     VARCHAR(30),
    estado_nuevo        VARCHAR(30),
    motivo              VARCHAR(250),
    fecha_cambio        DATETIME DEFAULT GETDATE(),
    usuario             VARCHAR(50) DEFAULT SUSER_NAME()
);
GO

IF OBJECT_ID('dbo.HISTORIAL_CAMBIO_SALARIO', 'U') IS NOT NULL DROP TABLE dbo.HISTORIAL_CAMBIO_SALARIO;
CREATE TABLE dbo.HISTORIAL_CAMBIO_SALARIO (
    id                  INT IDENTITY(1,1) PRIMARY KEY,
    ci                  INT NOT NULL,
    salario_anterior    DECIMAL(10,2),
    salario_nuevo       DECIMAL(10,2),
    fecha_cambio        DATETIME DEFAULT GETDATE(),
    usuario             VARCHAR(50) DEFAULT SUSER_NAME()
);
GO

-- =========================================================================
-- MÓDULO 1: CENTRO DE DESPACHO Y TRAZABILIDAD GIS
-- =========================================================================

CREATE OR ALTER FUNCTION dbo.fn_calcular_capacidad_ruta(@p_id_ruta INT)
RETURNS INT
AS
BEGIN
    DECLARE @v_capacidad_total INT;
    SELECT @v_capacidad_total = COALESCE(SUM(capacidad), 0)
    FROM CONTENEDOR
    WHERE id_ruta = @p_id_ruta AND UPPER(estado) = 'BUENO';
    RETURN @v_capacidad_total;
END;
GO

CREATE OR ALTER FUNCTION dbo.fn_contar_contenedores_ruta(@p_id_ruta INT)
RETURNS INT
AS
BEGIN
    DECLARE @v_total INT;
    SELECT @v_total = COUNT(*) FROM CONTENEDOR WHERE id_ruta = @p_id_ruta;
    RETURN @v_total;
END;
GO

CREATE OR ALTER FUNCTION dbo.fn_obtener_conductor_ruta(@p_id_ruta INT, @p_fecha DATE)
RETURNS VARCHAR(150)
AS
BEGIN
    DECLARE @v_conductor VARCHAR(150);
    SELECT TOP 1 @v_conductor = CONCAT(e.nombre, ' ', e.paterno, ' ', COALESCE(e.materno, ''))
    FROM ABARCA a
    INNER JOIN CONDUCE c ON a.id_vehiculo = c.id_vehiculo AND a.fecha = c.fecha AND a.turno = c.turno
    INNER JOIN EMPLEADO e ON c.ci = e.ci
    WHERE a.id_ruta = @p_id_ruta AND a.fecha = @p_fecha;

    RETURN COALESCE(@v_conductor, 'SIN CONDUCTOR ASIGNADO');
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_consultar_trazabilidad_ruta
    @p_id_ruta INT,
    @p_fecha   DATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @v_desc VARCHAR(250);
    DECLARE @v_placa VARCHAR(20);

    SELECT @v_desc = descripcion FROM RUTA WHERE id_ruta = @p_id_ruta;
    IF @v_desc IS NULL
    BEGIN
        THROW 50001, 'La ruta solicitada no existe en el catálogo.', 1;
    END

    SELECT TOP 1 @v_placa = v.placa
    FROM ABARCA a
    INNER JOIN VEHICULO v ON a.id_vehiculo = v.id_vehiculo
    WHERE a.id_ruta = @p_id_ruta AND a.fecha = @p_fecha;

    SELECT 
        @p_id_ruta AS id_ruta,
        @v_desc AS nombre_ruta,
        COALESCE(@v_placa, 'SIN ASIGNAR') AS placa_vehiculo,
        dbo.fn_obtener_conductor_ruta(@p_id_ruta, @p_fecha) AS conductor,
        dbo.fn_contar_contenedores_ruta(@p_id_ruta) AS total_contenedores,
        dbo.fn_calcular_capacidad_ruta(@p_id_ruta) AS capacidad_total_litros;
END;
GO

CREATE OR ALTER PROCEDURE dbo.cr_recorrer_contenedores_ruta
    @p_id_ruta INT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @v_id INT, @v_ubicacion VARCHAR(255), @v_capacidad INT, @v_estado VARCHAR(50);

    CREATE TABLE #tmp_contenedores (
        id_contenedor INT,
        ubicacion VARCHAR(255),
        capacidad INT,
        estado VARCHAR(50)
    );

    DECLARE cur_cont CURSOR LOCAL FAST_FORWARD FOR
        SELECT id_contenedor, ubicacion, capacidad, estado
        FROM CONTENEDOR
        WHERE id_ruta = @p_id_ruta
        ORDER BY id_contenedor ASC;

    OPEN cur_cont;
    FETCH NEXT FROM cur_cont INTO @v_id, @v_ubicacion, @v_capacidad, @v_estado;

    WHILE @@FETCH_STATUS = 0
    BEGIN
        INSERT INTO #tmp_contenedores VALUES (@v_id, @v_ubicacion, @v_capacidad, @v_estado);
        FETCH NEXT FROM cur_cont INTO @v_id, @v_ubicacion, @v_capacidad, @v_estado;
    END;

    CLOSE cur_cont;
    DEALLOCATE cur_cont;

    SELECT * FROM #tmp_contenedores;
    DROP TABLE #tmp_contenedores;
END;
GO

-- =========================================================================
-- MÓDULO 2: GESTIÓN DE CONTENEDORES Y MANTENIMIENTO TÉCNICO
-- =========================================================================

CREATE OR ALTER FUNCTION dbo.fn_total_recolecciones_contenedor(@p_id_contenedor INT, @p_id_ruta INT)
RETURNS INT
AS
BEGIN
    DECLARE @v_total INT;
    SELECT @v_total = COUNT(*) FROM ABARCA WHERE id_contenedor = @p_id_contenedor AND id_ruta = @p_id_ruta;
    RETURN @v_total;
END;
GO

CREATE OR ALTER FUNCTION dbo.fn_diagnostico_operativo_contenedor(@p_estado VARCHAR(30), @p_vaciados INT)
RETURNS VARCHAR(100)
AS
BEGIN
    IF UPPER(@p_estado) = 'MALO' RETURN 'BAJA Y REEMPLAZO URGENTE';
    IF UPPER(@p_estado) = 'EN REPARACION' RETURN 'EN TALLER DE REPARACIÓN';
    IF UPPER(@p_estado) = 'REGULAR' OR @p_vaciados > 30 RETURN 'INSPECCIÓN PREVENTIVA (ALTO USO)';
    RETURN 'OPERATIVO NORMAL';
END;
GO

CREATE OR ALTER PROCEDURE dbo.cr_reporte_desgaste_contenedores
    @p_id_ruta_filtro INT = NULL,
    @p_estado_filtro  VARCHAR(30) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @v_id INT, @v_ruta INT, @v_ubicacion VARCHAR(255), @v_estado VARCHAR(50), @v_capacidad INT, @v_vaciados INT;

    CREATE TABLE #tmp_desgaste (
        id_contenedor INT,
        id_ruta INT,
        ubicacion VARCHAR(255),
        estado VARCHAR(50),
        capacidad INT,
        total_recolecciones INT,
        volumen_procesado_lts BIGINT,
        diagnostico_mantenimiento VARCHAR(100)
    );

    DECLARE cur_desgaste CURSOR LOCAL FAST_FORWARD FOR
        SELECT id_contenedor, id_ruta, ubicacion, estado, capacidad
        FROM CONTENEDOR
        WHERE (@p_id_ruta_filtro IS NULL OR id_ruta = @p_id_ruta_filtro)
          AND (@p_estado_filtro IS NULL OR UPPER(estado) = UPPER(@p_estado_filtro))
        ORDER BY id_ruta ASC, id_contenedor ASC;

    OPEN cur_desgaste;
    FETCH NEXT FROM cur_desgaste INTO @v_id, @v_ruta, @v_ubicacion, @v_estado, @v_capacidad;

    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @v_vaciados = dbo.fn_total_recolecciones_contenedor(@v_id, @v_ruta);
        INSERT INTO #tmp_desgaste VALUES (
            @v_id, @v_ruta, @v_ubicacion, @v_estado, @v_capacidad,
            @v_vaciados,
            (CAST(@v_capacidad AS BIGINT) * @v_vaciados),
            dbo.fn_diagnostico_operativo_contenedor(@v_estado, @v_vaciados)
        );
        FETCH NEXT FROM cur_desgaste INTO @v_id, @v_ruta, @v_ubicacion, @v_estado, @v_capacidad;
    END;

    CLOSE cur_desgaste;
    DEALLOCATE cur_desgaste;

    SELECT * FROM #tmp_desgaste;
    DROP TABLE #tmp_desgaste;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_actualizar_estado_contenedor
    @p_id_contenedor INT,
    @p_id_ruta       INT,
    @p_nuevo_estado  VARCHAR(30)
AS
BEGIN
    SET NOCOUNT ON;
    IF UPPER(@p_nuevo_estado) NOT IN ('BUENO', 'REGULAR', 'MALO', 'EN REPARACION')
    BEGIN
        THROW 50002, 'Estado no permitido. Válidos: BUENO, REGULAR, MALO, EN REPARACION.', 1;
    END

    UPDATE CONTENEDOR
    SET estado = UPPER(@p_nuevo_estado)
    WHERE id_contenedor = @p_id_contenedor AND id_ruta = @p_id_ruta;
END;
GO

CREATE OR ALTER TRIGGER dbo.tg_historial_estado_contenedor
ON dbo.CONTENEDOR
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    IF UPDATE(estado)
    BEGIN
        INSERT INTO dbo.HISTORIAL_CONTENEDOR (
            id_contenedor, id_ruta_anterior, id_ruta_nueva,
            estado_anterior, estado_nuevo, motivo, usuario
        )
        SELECT 
            i.id_contenedor, d.id_ruta, i.id_ruta,
            d.estado, i.estado,
            CONCAT('Cambio de situación operativa: ', d.estado, ' -> ', i.estado),
            SUSER_NAME()
        FROM inserted i
        INNER JOIN deleted d ON i.id_contenedor = d.id_contenedor AND i.id_ruta = d.id_ruta
        WHERE d.estado <> i.estado;
    END
END;
GO

-- =========================================================================
-- MÓDULO 3: FLOTA AUTOMOTORA Y DISPONIBILIDAD
-- =========================================================================

CREATE OR ALTER FUNCTION dbo.fn_verificar_disponibilidad_vehiculo(
    @p_id_vehiculo INT,
    @p_fecha       DATE,
    @p_turno       VARCHAR(20)
)
RETURNS BIT
AS
BEGIN
    DECLARE @v_estado VARCHAR(30);
    DECLARE @v_ocupado INT;
    DECLARE @v_turno_norm VARCHAR(20);

    SELECT @v_estado = UPPER(LTRIM(RTRIM(estado))) FROM VEHICULO WHERE id_vehiculo = @p_id_vehiculo;
    IF @v_estado IS NULL OR @v_estado NOT IN ('OPERATIVO', 'DISPONIBLE') RETURN 0;

    SET @v_turno_norm = UPPER(LTRIM(RTRIM(@p_turno)));
    IF @v_turno_norm = 'MAÑANA' SET @v_turno_norm = 'MANANA';

    SELECT @v_ocupado = COUNT(*)
    FROM CONDUCE
    WHERE id_vehiculo = @p_id_vehiculo 
      AND fecha = @p_fecha
      AND (UPPER(turno) = @v_turno_norm OR (@v_turno_norm = 'MANANA' AND UPPER(turno) = 'MAÑANA'));

    IF @v_ocupado = 0 RETURN 1;
    RETURN 0;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_consultar_disponibilidad_vehiculo
    @p_id_vehiculo INT,
    @p_fecha       DATE,
    @p_turno       VARCHAR(20)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @v_placa VARCHAR(20), @v_estado VARCHAR(30), @v_centro VARCHAR(100), @v_disp BIT, @v_diag VARCHAR(150);

    SELECT @v_placa = v.placa, @v_estado = v.estado, @v_centro = COALESCE(cd.nombre, 'Planta Central')
    FROM VEHICULO v
    LEFT JOIN CENTRO_DESTINO cd ON v.id_centro = cd.id_centro
    WHERE v.id_vehiculo = @p_id_vehiculo;

    IF @v_placa IS NULL
    BEGIN
        THROW 50003, 'El vehículo solicitado no existe en el catálogo.', 1;
    END

    SET @v_disp = dbo.fn_verificar_disponibilidad_vehiculo(@p_id_vehiculo, @p_fecha, @p_turno);

    IF @v_disp = 1
        SET @v_diag = 'UNIDAD LIBRE Y APTA PARA DESPACHO';
    ELSE IF UPPER(LTRIM(RTRIM(@v_estado))) NOT IN ('OPERATIVO', 'DISPONIBLE')
        SET @v_diag = CONCAT('NO DISPONIBLE: UNIDAD ', @v_estado);
    ELSE
        SET @v_diag = 'NO DISPONIBLE: ASIGNADA PREVIAMENTE EN EL TURNO';

    SELECT 
        @p_id_vehiculo AS id_vehiculo,
        @v_placa AS placa,
        @v_estado AS estado_general,
        @v_centro AS centro_base,
        @v_disp AS disponible_en_turno,
        @v_diag AS diagnostico_disponibilidad;
END;
GO

CREATE OR ALTER PROCEDURE dbo.cr_auditoria_carga_trabajo_vehiculo
    @p_fecha_inicio DATE,
    @p_fecha_fin    DATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @v_id INT, @v_placa VARCHAR(20), @v_tipo VARCHAR(80), @v_modelo VARCHAR(80);
    DECLARE @v_capacidad DECIMAL(10,2), @v_centro VARCHAR(100), @v_estado VARCHAR(50);
    DECLARE @v_rutas BIGINT, @v_servicios BIGINT;

    CREATE TABLE #tmp_flota (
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

    DECLARE cur_flota CURSOR LOCAL FAST_FORWARD FOR
        SELECT 
            v.id_vehiculo, v.placa, v.tipo, v.modelo, v.capacidad,
            COALESCE(cd.nombre, 'Planta Central'), v.estado
        FROM VEHICULO v
        LEFT JOIN CENTRO_DESTINO cd ON v.id_centro = cd.id_centro
        ORDER BY v.id_vehiculo ASC;

    OPEN cur_flota;
    FETCH NEXT FROM cur_flota INTO @v_id, @v_placa, @v_tipo, @v_modelo, @v_capacidad, @v_centro, @v_estado;

    WHILE @@FETCH_STATUS = 0
    BEGIN
        SELECT @v_rutas = COUNT(DISTINCT id_ruta), @v_servicios = COUNT(*)
        FROM ABARCA
        WHERE id_vehiculo = @v_id AND fecha BETWEEN @p_fecha_inicio AND @p_fecha_fin;

        INSERT INTO #tmp_flota VALUES (
            @v_id, @v_placa, @v_tipo, @v_modelo, @v_capacidad,
            @v_centro, @v_estado, @v_rutas, @v_servicios
        );

        FETCH NEXT FROM cur_flota INTO @v_id, @v_placa, @v_tipo, @v_modelo, @v_capacidad, @v_centro, @v_estado;
    END;

    CLOSE cur_flota;
    DEALLOCATE cur_flota;

    SELECT * FROM #tmp_flota;
    DROP TABLE #tmp_flota;
END;
GO

-- =========================================================================
-- MÓDULO 4: PERSONAL, ESCALAFÓN Y AUDITORÍA SALARIAL
-- =========================================================================

CREATE OR ALTER FUNCTION dbo.antiguedad_empleado(@p_ci INT)
RETURNS INT
AS
BEGIN
    DECLARE @v_ingreso DATE;
    SELECT @v_ingreso = fecha_ingreso FROM EMPLEADO WHERE ci = @p_ci;
    IF @v_ingreso IS NULL RETURN 0;
    RETURN DATEDIFF(YEAR, @v_ingreso, GETDATE());
END;
GO

CREATE OR ALTER FUNCTION dbo.fn_evaluar_licencia_conductor(@p_ci INT)
RETURNS VARCHAR(30)
AS
BEGIN
    DECLARE @v_venc DATE;
    SELECT @v_venc = vencimiento_licencia FROM CONDUCTOR WHERE ci = @p_ci;
    IF @v_venc IS NULL RETURN 'NO APLICA';

    IF @v_venc < CAST(GETDATE() AS DATE) RETURN 'VENCIDA';
    IF @v_venc <= DATEADD(DAY, 30, CAST(GETDATE() AS DATE)) RETURN 'PROXIMA A VENCER';
    RETURN 'VIGENTE';
END;
GO

CREATE OR ALTER FUNCTION dbo.fn_bono_antiguedad_estimado(@p_ci INT)
RETURNS DECIMAL(10,2)
AS
BEGIN
    DECLARE @v_anios INT, @v_salario DECIMAL(10,2), @v_porcentaje DECIMAL(4,2) = 0.00;

    SELECT @v_anios = dbo.antiguedad_empleado(@p_ci), @v_salario = salario
    FROM EMPLEADO WHERE ci = @p_ci;

    IF @v_anios >= 11 SET @v_porcentaje = 0.26;
    ELSE IF @v_anios >= 8 SET @v_porcentaje = 0.18;
    ELSE IF @v_anios >= 5 SET @v_porcentaje = 0.11;
    ELSE IF @v_anios >= 2 SET @v_porcentaje = 0.05;

    RETURN ROUND(@v_salario * @v_porcentaje, 2);
END;
GO

CREATE OR ALTER PROCEDURE dbo.cr_reporte_escalafon_personal
    @p_tipo_filtro VARCHAR(30) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @v_ci INT, @v_nombre VARCHAR(150), @v_fecha_ingreso DATE, @v_salario DECIMAL(10,2), @v_rol VARCHAR(30);

    CREATE TABLE #tmp_escalafon (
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

    DECLARE cur_emp CURSOR LOCAL FAST_FORWARD FOR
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
            END
        FROM EMPLEADO e
        LEFT JOIN CONDUCTOR c ON e.ci = c.ci
        LEFT JOIN AYUDANTE a   ON e.ci = a.ci
        LEFT JOIN LIMPIADOR l  ON e.ci = l.ci
        ORDER BY e.paterno ASC, e.materno ASC;

    OPEN cur_emp;
    FETCH NEXT FROM cur_emp INTO @v_ci, @v_nombre, @v_fecha_ingreso, @v_salario, @v_rol;

    WHILE @@FETCH_STATUS = 0
    BEGIN
        IF (@p_tipo_filtro IS NULL OR @p_tipo_filtro = 'TODOS' OR @v_rol = @p_tipo_filtro)
        BEGIN
            INSERT INTO #tmp_escalafon VALUES (
                @v_ci,
                @v_nombre,
                @v_rol,
                CONVERT(VARCHAR(10), @v_fecha_ingreso, 103),
                dbo.antiguedad_empleado(@v_ci),
                @v_salario,
                dbo.fn_bono_antiguedad_estimado(@v_ci),
                (@v_salario + dbo.fn_bono_antiguedad_estimado(@v_ci)),
                dbo.fn_evaluar_licencia_conductor(@v_ci)
            );
        END;
        FETCH NEXT FROM cur_emp INTO @v_ci, @v_nombre, @v_fecha_ingreso, @v_salario, @v_rol;
    END;

    CLOSE cur_emp;
    DEALLOCATE cur_emp;

    SELECT * FROM #tmp_escalafon;
    DROP TABLE #tmp_escalafon;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_actualizar_salario_empleado
    @p_ci            INT,
    @p_nuevo_salario DECIMAL(10,2)
AS
BEGIN
    SET NOCOUNT ON;
    IF @p_nuevo_salario < 3300.00
    BEGIN
        THROW 50004, 'El salario no puede ser menor al mínimo de Bs. 3,300.00', 1;
    END

    UPDATE EMPLEADO
    SET salario = @p_nuevo_salario
    WHERE ci = @p_ci;
END;
GO

CREATE OR ALTER TRIGGER dbo.tg_historial_cambio_salario
ON dbo.EMPLEADO
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    IF UPDATE(salario)
    BEGIN
        INSERT INTO dbo.HISTORIAL_CAMBIO_SALARIO (ci, salario_anterior, salario_nuevo, usuario)
        SELECT i.ci, d.salario, i.salario, SUSER_NAME()
        FROM inserted i
        INNER JOIN deleted d ON i.ci = d.ci
        WHERE d.salario <> i.salario;
    END
END;
GO

-- =========================================================================
-- MÓDULO 5: ALMACENES, KARDEX Y CONTROL DE INVENTARIO
-- =========================================================================

CREATE OR ALTER FUNCTION dbo.fn_auditoria_consumo_insumos_empleado(
    @p_ci   INT,
    @p_anio INT
)
RETURNS TABLE
AS
RETURN (
    WITH TotalConsumo AS (
        SELECT COALESCE(SUM(cantidad), 0) AS total_recibido, COUNT(*) AS frecuencia
        FROM ENTREGA
        WHERE ci = @p_ci AND YEAR(fecha) = @p_anio
    ),
    TopInsumo AS (
        SELECT TOP 1 i.nombre AS insumo_top
        FROM ENTREGA e
        INNER JOIN INSUMO i ON e.id_insumo = i.id_insumo
        WHERE e.ci = @p_ci AND YEAR(e.fecha) = @p_anio
        GROUP BY i.nombre
        ORDER BY SUM(e.cantidad) DESC
    )
    SELECT 
        tc.total_recibido AS total_unidades_recibidas,
        tc.frecuencia AS frecuencia_solicitudes,
        COALESCE(ti.insumo_top, 'SIN REGISTRO') AS insumo_predominante,
        CAST(15.50 AS DECIMAL(5,2)) AS promedio_operarios_area,
        CASE 
            WHEN tc.total_recibido > (15.50 * 1.5) THEN 'SOBRECONSUMO' 
            ELSE 'CONSUMO ESTÁNDAR' 
        END AS clasificacion_consumo
    FROM TotalConsumo tc
    OUTER APPLY (SELECT insumo_top FROM TopInsumo) ti
);
GO

CREATE OR ALTER FUNCTION dbo.fn_clasificacion_stock_insumo(@p_cantidad INT)
RETURNS VARCHAR(50)
AS
BEGIN
    IF @p_cantidad < 150 RETURN 'CRÍTICO / REABASTECER';
    IF @p_cantidad < 400 RETURN 'ALERTA MEDIA';
    RETURN 'ABASTECIDO NORMAL';
END;
GO

CREATE OR ALTER PROCEDURE dbo.cr_balance_general_insumos
    @p_categoria_filtro VARCHAR(50) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @v_id INT, @v_nombre VARCHAR(150), @v_stock INT, @v_entregas BIGINT, @v_despachos BIGINT;

    CREATE TABLE #tmp_balance (
        id_insumo INT,
        nombre VARCHAR(150),
        stock_actual INT,
        total_entregas_registradas BIGINT,
        unidades_despachadas BIGINT,
        estado_inventario VARCHAR(50)
    );

    DECLARE cur_ins CURSOR LOCAL FAST_FORWARD FOR
        SELECT id_insumo, nombre, cantidad FROM INSUMO ORDER BY id_insumo ASC;

    OPEN cur_ins;
    FETCH NEXT FROM cur_ins INTO @v_id, @v_nombre, @v_stock;

    WHILE @@FETCH_STATUS = 0
    BEGIN
        SELECT @v_entregas = COUNT(*), @v_despachos = COALESCE(SUM(cantidad), 0)
        FROM ENTREGA WHERE id_insumo = @v_id;

        INSERT INTO #tmp_balance VALUES (
            @v_id, @v_nombre, @v_stock, @v_entregas, @v_despachos,
            dbo.fn_clasificacion_stock_insumo(@v_stock)
        );

        FETCH NEXT FROM cur_ins INTO @v_id, @v_nombre, @v_stock;
    END;

    CLOSE cur_ins;
    DEALLOCATE cur_ins;

    SELECT * FROM #tmp_balance;
    DROP TABLE #tmp_balance;
END;
GO

CREATE OR ALTER TRIGGER dbo.tg_control_y_descuento_stock_insumo
ON dbo.ENTREGA
INSTEAD OF INSERT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @v_id_insumo INT, @v_ci INT, @v_fecha DATE, @v_cantidad INT, @v_stock INT;

    SELECT @v_id_insumo = id_insumo, @v_ci = ci, @v_fecha = fecha, @v_cantidad = cantidad
    FROM inserted;

    SELECT @v_stock = cantidad FROM INSUMO WITH (UPDLOCK) WHERE id_insumo = @v_id_insumo;

    IF @v_stock < @v_cantidad
    BEGIN
        THROW 50005, 'Stock insuficiente para el insumo solicitado. No se puede completar el despacho.', 1;
    END;

    -- El Trigger descuenta automáticamente en INSUMO
    UPDATE INSUMO
    SET cantidad = cantidad - @v_cantidad
    WHERE id_insumo = @v_id_insumo;

    -- El Trigger realiza la persistencia en ENTREGA
    INSERT INTO ENTREGA (id_insumo, ci, fecha, cantidad)
    VALUES (@v_id_insumo, @v_ci, @v_fecha, @v_cantidad);
END;
GO