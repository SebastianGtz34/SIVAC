-- ============================================================================
-- SIVAC — Sistema de Vacantes y Contratación (MESS)
-- Esquema completo de la base de datos mess_sivac.
--
-- ESTE ES EL ÚNICO ARCHIVO SQL DEL PROYECTO. Cualquier cambio de esquema se
-- edita AQUÍ; no se crean scripts de migración ni de datos demo aparte.
-- Instalar o reinstalar = ejecutar este archivo:
--
--   mysql -u USER -p --default-character-set=utf8mb4 < database.sql
--
-- (el --default-character-set importa: sin él los acentos se corrompen).
--
-- Idempotente: se puede ejecutar más de una vez sin romper datos existentes
-- (CREATE TABLE IF NOT EXISTS + INSERT IGNORE en los catálogos).
--
-- ⚠️ OJO, la otra cara de lo mismo: si una tabla YA existe, este script NO la
-- altera. SIVAC **está en producción con datos reales**, así que reimportar allá
-- no actualiza nada y borrar la BD para reinstalar no es opción: todo cambio de
-- esquema se edita aquí Y se aplica a mano con ALTER en producción. Los ALTER
-- pendientes viven en DESPLIEGUE.md.
--
-- En cPanel: crear la BD desde el panel (respetando el prefijo de la cuenta)
-- y ejecutar este script SIN la línea CREATE DATABASE si el panel la pre-crea.
-- El usuario MySQL de la aplicación necesita además SELECT sobre mess_rrhh
-- (usuarios, departamento, puesto, region).
-- ============================================================================

CREATE DATABASE IF NOT EXISTS mess_sivac
    CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
USE mess_sivac;

-- ----------------------------------------------------------------------------
-- Vacantes / requisiciones de personal
-- departamento = id en mess_rrhh.departamento (cross-DB, sin FK física)
-- id_puesto    = id en mess_rrhh.puesto (catálogo); `puesto` conserva el nombre
--   como snapshot legible para que el histórico no cambie si RRHH lo renombra.
-- region       = id en mess_rrhh.region — snapshot del solicitante al crear.
-- tipo         = tipo de contratación real. 'practicas' recorta el flujo (se
--   salta la propuesta económica); 'temporal' y 'permanente' llevan el flujo
--   estándar. 'temporal' además captura duracion_meses + motivo_temporal.
-- no_empleado_solicitante = dueño de la vacante (aprueba CVs, da disponibilidad)
-- origen       = quién levantó la requisición. 'solicitante' (el jefe) nace en
--   'pendiente_vobo' y requiere VoBo de RRHH; 'rrhh' nace 'abierta'.
-- creador_por = quién capturó la vacante (RRHH o el propio solicitante).
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS vacantes (
    id            INT UNSIGNED NOT NULL AUTO_INCREMENT,
    folio         VARCHAR(20)  NOT NULL COMMENT 'VAC-AAAA-#### generado por el sistema',
    puesto        VARCHAR(150) NOT NULL COMMENT 'nombre del puesto (snapshot de mess_rrhh.puesto)',
    id_puesto     INT UNSIGNED NULL COMMENT 'id de mess_rrhh.puesto (catálogo, sin FK física)',
    tipo          ENUM('temporal','permanente','practicas') NOT NULL DEFAULT 'permanente'
                  COMMENT 'tipo de contratación; practicas = flujo corto (sin propuesta)',
    duracion_meses  SMALLINT UNSIGNED NULL COMMENT 'sólo temporal: duración en meses',
    motivo_temporal VARCHAR(255) NULL COMMENT 'sólo temporal: motivo de la contratación',
    departamento  INT UNSIGNED NOT NULL COMMENT 'id de mess_rrhh.departamento (área solicitante)',
    region        INT UNSIGNED NULL COMMENT 'id de mess_rrhh.region — snapshot del solicitante',
    no_empleado_solicitante INT UNSIGNED NOT NULL COMMENT 'dueño: aprueba CVs y da disponibilidad',
    descripcion   TEXT NULL COMMENT 'descripción y requisitos del puesto',
    posiciones    INT UNSIGNED NOT NULL DEFAULT 1,
    estatus       ENUM('pendiente_vobo','abierta','en_proceso','pausada',
                       'cerrada','cancelada','rechazada')
                  NOT NULL DEFAULT 'abierta',
    motivo_cancelacion TEXT NULL,
    creador_por   INT UNSIGNED NOT NULL COMMENT 'quién capturó la vacante',
    origen        ENUM('rrhh','solicitante') NOT NULL DEFAULT 'rrhh'
                  COMMENT 'quién levantó la requisición',
    vobo_por      INT UNSIGNED NULL COMMENT 'RRHH que dio el visto bueno',
    vobo_fecha    DATETIME NULL,
    motivo_rechazo TEXT NULL COMMENT 'por qué RRHH rechazó la requisición',
    fecha_cierre  DATETIME NULL,
    fecha_creacion      DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    fecha_actualizacion DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (id),
    UNIQUE KEY uq_vacante_folio (folio),
    KEY idx_vacante_estado (estatus),
    KEY idx_vacante_solicitante (no_empleado_solicitante),
    KEY idx_vacante_depto (departamento),
    KEY idx_vacante_region (region),
    KEY idx_vacante_tipo (tipo)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ----------------------------------------------------------------------------
-- Candidatos (captura interna por RRHH; CV validado por firma de bytes)
-- El estatus SOLO se cambia vía includes/flujo.php (mapa de transiciones).
-- El pipeline arranca en 'enviado_solicitante' (retro RRHH 2026-10-16: RRHH
-- registra al candidato desde la vacante y con eso ya es del jefe; 'aspirante'
-- queda sólo en fichas anteriores). La aprobación del solicitante es
-- 'aprobado_jefe' (vocabulario de la BD).
--
-- Hay UNA sola entrevista agendada en el sistema: la del jefe
-- (entrevista_confirmada → entrevistado). La entrevista de RRHH ocurre FUERA del
-- sistema y deja constancia en entrevista_rrhh_fecha / entrevista_rrhh_resultado;
-- como el psicométrico, se captura en cualquier momento y es obligatoria para
-- salir de 'entrevistado' (propuesta o, en prácticas, documentación). El ENUM
-- es la unión de ambas ramas; qué transiciones son válidas depende de
-- vacantes.tipo y lo resuelve includes/flujo.php (temporal/permanente pasan por
-- propuesta económica; practicas se la salta).
-- El bloque psicometrico_* es PURAMENTE INFORMATIVO: no bloquea transiciones ni
-- descarta a nadie; se muestra al jefe incluidos los 'no_apto'.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS candidatos (
    id           INT UNSIGNED NOT NULL AUTO_INCREMENT,
    id_vacante   INT UNSIGNED NOT NULL,
    -- Una PERSONA puede estar en varias vacantes. En vez de volver el estatus un
    -- par (candidato, vacante) —que obligaría a reescribir todo el pipeline—, cada
    -- postulación es su propia fila y esta columna las hermana: NULL en la primera,
    -- el id de esa primera en cada copia. La «llave de persona» es entonces
    -- COALESCE(id_origen, id), y es la que comparten sus documentos: lo que ya
    -- entregó no se le vuelve a pedir aunque se postule a otra vacante.
    -- Sin FK a propósito: si algún día se borra la ficha original, las copias deben
    -- sobrevivir como procesos independientes, no caer en cascada.
    id_origen    INT UNSIGNED NULL COMMENT 'ficha original si ésta es una postulación copiada; NULL si es la primera',
    nombre       VARCHAR(150) NOT NULL,
    apellidos    VARCHAR(500) NOT NULL,
    correo       VARCHAR(150) NOT NULL,
    telefono     VARCHAR(30)  NULL,
    cv_archivo   VARCHAR(100) NULL COMMENT 'nombre aleatorio en uploads/cv/',
    cv_nombre_original VARCHAR(255) NULL,
    cv_tamano    INT UNSIGNED NULL COMMENT 'bytes',
    -- Retro 2026-10-29: «¿el jefe ya abrió el CV?». Lo marca descargar.php la
    -- PRIMERA vez que lo abre el solicitante de la vacante; RRHH abriéndolo no cuenta.
    cv_abierto_jefe DATETIME NULL COMMENT 'primera vez que el solicitante abrió el CV; NULL = sin abrir',
    estatus ENUM('aspirante','enviado_solicitante','aprobado_jefe',
                'entrevista_confirmada','entrevistado',
                'propuesta_enviada','propuesta_expirada','propuesta_aceptada',
                'documentacion','contratado','descartado')
           NOT NULL DEFAULT 'enviado_solicitante',
    entrevista_rrhh_fecha    DATE NULL COMMENT 'constancia: fecha de la entrevista de RRHH (fuera del sistema)',
    entrevista_rrhh_resultado ENUM('apto','no_apto') NULL COMMENT 'constancia: veredicto de la entrevista de RRHH',
    entrevista_rrhh_observaciones TEXT NULL COMMENT 'constancia: observaciones de la entrevista de RRHH',
    psicometrico_fecha         DATE NULL COMMENT 'psicométrico (informativo): fecha de aplicación',
    psicometrico_calificacion  VARCHAR(30) NULL COMMENT 'string libre a propósito; sin lógica numérica encima',
    psicometrico_resultado     ENUM('apto','no_apto') NULL COMMENT 'informativo: NO bloquea transiciones ni descarta',
    psicometrico_observaciones TEXT NULL COMMENT 'psicométrico: observaciones',
    etapa_descarte  VARCHAR(50) NULL COMMENT 'etapa en la que fue descartado',
    motivo_descarte TEXT NULL,
    -- Retro 2026-10-29: un descartado sale solo de la pestaña del jefe al mes del
    -- descarte; con «Ocultar» el jefe lo quita antes. Sólo aplica a descartados.
    oculto_jefe DATETIME NULL COMMENT 'el jefe lo quitó de su pestaña antes del mes; NULL = no',
    nave    INT UNSIGNED NULL COMMENT 'id de mess_rrhh.nave (catálogo, sin FK); lo asigna RRHH, viaja al alta como SEDE',
    region  INT UNSIGNED NULL COMMENT 'id de mess_rrhh.region (catálogo, sin FK); asignación para el alta',
    -- La lista de herramientas se la pasa el JEFE a Almacén por su cuenta; SIVAC
    -- sólo guarda que ya lo hizo, para decírselo a Almacén en el aviso del alta.
    -- Lo marca el jefe al aprobar al candidato en su entrevista.
    herramientas_notificadas TINYINT(1) NOT NULL DEFAULT 0 COMMENT 'el jefe ya envió la lista de herramientas a Almacén',
    creador_por  INT UNSIGNED NOT NULL,
    fecha_creacion      DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    fecha_actualizacion DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (id),
    KEY idx_cand_vacante (id_vacante),
    KEY idx_cand_estado (estatus),
    KEY idx_cand_origen (id_origen),
    CONSTRAINT fk_cand_vacante FOREIGN KEY (id_vacante)
        REFERENCES vacantes (id) ON DELETE RESTRICT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ----------------------------------------------------------------------------
-- Historial de transiciones (auditoría; solo lo escribe includes/flujo.php)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS candidatos_historial (
    id              INT UNSIGNED NOT NULL AUTO_INCREMENT,
    id_candidato    INT UNSIGNED NOT NULL,
    estatus_anterior VARCHAR(30) NOT NULL,
    estatus_nuevo    VARCHAR(30) NOT NULL,
    no_empleado     INT UNSIGNED NOT NULL COMMENT 'quién ejecutó la transición',
    comentario      TEXT NULL,
    fecha_creacion  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (id),
    KEY idx_hist_candidato (id_candidato),
    CONSTRAINT fk_hist_candidato FOREIGN KEY (id_candidato)
        REFERENCES candidatos (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ----------------------------------------------------------------------------
-- Citas de entrevista: el solicitante da 2 opciones, RRHH confirma una.
-- 1:N — reprogramar = cancelar la vigente y crear una nueva.
-- En el sistema solo se agenda la entrevista del jefe/solicitante; la de RRHH
--   ocurre fuera y solo deja constancia en la tabla candidatos. tipo se conserva
--   como ENUM por compatibilidad, pero hoy siempre vale 'jefe'.
-- notas = comentarios de quien agenda (contexto para el entrevistador); viajan
--   en el correo de confirmación.
-- duracion_aprox = NOT NULL (la app la inserta vacía si no se captura).
--
-- VoBo de los cambios del jefe (retro 2026-10-29): si ya hay una fecha VIGENTE
-- (pendiente o confirmada), cambiarla no la toca: la propuesta nace 'por_aprobar'
-- y RRHH le da el VoBo (la vigente se cancela y ésta pasa a 'pendiente') o la
-- rechaza con motivo ('no_aprobada', y sigue la vigente). vobo_* dice quién y
-- cuándo; en las citas anteriores a la regla va NULL.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS citas (
    id            INT UNSIGNED NOT NULL AUTO_INCREMENT,
    id_candidato  INT UNSIGNED NOT NULL,
    tipo          ENUM('jefe') NOT NULL DEFAULT 'jefe'
                  COMMENT 'entrevista del jefe/solicitante (única agendada en el sistema)',
    opcion1       DATETIME NOT NULL,
    opcion2       DATETIME NOT NULL,
    estatus       ENUM('pendiente','confirmada','realizada','cancelada','rechazada','por_aprobar','no_aprobada')
                  NOT NULL DEFAULT 'pendiente'
                  COMMENT 'rechazada = el candidato no pudo en ninguna; por_aprobar/no_aprobada = cambio del jefe esperando o sin VoBo de RRHH',
    opcion_confirmada TINYINT(1) NULL COMMENT '1 u 2',
    fecha_confirmada  DATETIME NULL COMMENT 'fecha/hora final de la entrevista',
    fecha_candidato   DATETIME NULL COMMENT 'otra fecha que pidió el candidato al rechazar las dos (opcional)',
    duracion_aprox VARCHAR(100) NOT NULL,
    confirmada_por    INT UNSIGNED NULL COMMENT 'RRHH que confirmó',
    vobo_por      INT UNSIGNED NULL COMMENT 'RRHH que dio o negó el VoBo al cambio de fechas del jefe',
    vobo_fecha    DATETIME NULL,
    vobo_motivo   VARCHAR(500) NULL COMMENT 'por qué RRHH no aprobó el cambio',
    notas         TEXT NULL,
    fecha_creacion      DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    fecha_actualizacion DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (id),
    KEY idx_cita_candidato (id_candidato),
    KEY idx_cita_estado (estatus),
    CONSTRAINT fk_cita_candidato FOREIGN KEY (id_candidato)
        REFERENCES candidatos (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ----------------------------------------------------------------------------
-- Comentarios sobre el candidato, al estilo de los de ticketsBI (retro
-- 2026-10-29). Los escriben RRHH y el jefe dueño de la vacante.
-- es_interno = 1 → nota de RRHH que el jefe NO ve. Lo puede marcar sólo RRHH;
--   lo que escribe el jefe siempre es para RRHH.
-- Es por FICHA (postulación), no por persona: cada vacante tiene su jefe.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS candidatos_comentarios (
    id            INT UNSIGNED NOT NULL AUTO_INCREMENT,
    id_candidato  INT UNSIGNED NOT NULL,
    no_empleado   INT UNSIGNED NOT NULL COMMENT 'quién lo escribió',
    comentario    TEXT NOT NULL,
    es_interno    TINYINT(1) NOT NULL DEFAULT 0 COMMENT '1 = sólo RRHH',
    fecha_creacion DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (id),
    KEY idx_coment_candidato (id_candidato),
    CONSTRAINT fk_coment_candidato FOREIGN KEY (id_candidato)
        REFERENCES candidatos (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ----------------------------------------------------------------------------
-- Notas generales del PUESTO (vacante), no de un candidato (pedido de RRHH,
-- 2026-11-03): actualizaciones de la búsqueda que lee el jefe dueño de la
-- vacante, y él puede contestar. No hay notas internas: para eso están los
-- comentarios internos de cada candidato.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS vacantes_comentarios (
    id            INT UNSIGNED NOT NULL AUTO_INCREMENT,
    id_vacante    INT UNSIGNED NOT NULL,
    no_empleado   INT UNSIGNED NOT NULL COMMENT 'quién lo escribió',
    comentario    TEXT NOT NULL,
    fecha_creacion DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (id),
    KEY idx_coment_vacante (id_vacante),
    CONSTRAINT fk_coment_vacante FOREIGN KEY (id_vacante)
        REFERENCES vacantes (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ----------------------------------------------------------------------------
-- Propuestas económicas con periodo de caducidad.
-- 1:N — si expira se puede reenviar una nueva.
-- capturado_por = RRHH que registró la propuesta.
-- documento = NOT NULL (la app lo inserta vacío por ahora).
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS propuestas (
    id            INT UNSIGNED NOT NULL AUTO_INCREMENT,
    id_candidato  INT UNSIGNED NOT NULL,
    condiciones   TEXT NULL COMMENT 'resumen de condiciones enviadas',
    fecha_envio   DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    fecha_caducidad DATE NOT NULL,
    estatus       ENUM('enviada','aceptada','rechazada','expirada')
                  NOT NULL DEFAULT 'enviada',
    fecha_respuesta DATETIME NULL,
    capturado_por INT UNSIGNED NOT NULL,
    documento     VARCHAR(250) NOT NULL,
    PRIMARY KEY (id),
    KEY idx_prop_candidato (id_candidato),
    KEY idx_prop_estado_caducidad (estatus, fecha_caducidad),
    CONSTRAINT fk_prop_candidato FOREIGN KEY (id_candidato)
        REFERENCES candidatos (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ----------------------------------------------------------------------------
-- Contrataciones (cierre): 1:1 con candidato en documentación/alta
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS contrataciones (
    id            INT UNSIGNED NOT NULL AUTO_INCREMENT,
    id_candidato  INT UNSIGNED NOT NULL,
    fecha_ingreso DATE NULL,
    fecha_limite_documentos DATE NULL,
    prorrogas     INT UNSIGNED NOT NULL DEFAULT 0,
    reglamento_enviado DATETIME NULL COMMENT 'cuándo se envió el reglamento de ingreso',
    alta_notificada    DATETIME NULL COMMENT 'cuándo se avisó a las áreas del catálogo',
    -- Datos que sólo sirven para los avisos del alta: los teclea RRHH al
    -- completar la contratación, no salen de ningún otro lado del proceso.
    -- Los tres flags van a Cuenta de gastos y a Sistemas.
    req_viaticos  TINYINT(1) NOT NULL DEFAULT 0 COMMENT '¿necesita tarjeta de viáticos?',
    req_celular   TINYINT(1) NOT NULL DEFAULT 0 COMMENT '¿necesita celular?',
    req_equipo    TINYINT(1) NOT NULL DEFAULT 0 COMMENT '¿necesita computadora o laptop?',
    estatus       ENUM('documentacion','completada','cancelada')
                  NOT NULL DEFAULT 'documentacion',
    notas         TEXT NULL,
    fecha_creacion      DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    fecha_actualizacion DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (id),
    UNIQUE KEY uq_contr_candidato (id_candidato),
    CONSTRAINT fk_contr_candidato FOREIGN KEY (id_candidato)
        REFERENCES candidatos (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ----------------------------------------------------------------------------
-- Catálogo de tipos de documento requeridos para el alta
-- estatus = activo/inactivo (la app lo expone como 'activo' vía alias).
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS documentos_tipos (
    id          INT UNSIGNED NOT NULL AUTO_INCREMENT,
    nombre      VARCHAR(100) NOT NULL,
    obligatorio TINYINT(1) NOT NULL DEFAULT 1,
    estatus     TINYINT(1) NOT NULL DEFAULT 1,
    PRIMARY KEY (id),
    UNIQUE KEY uq_doctipo_nombre (nombre)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ----------------------------------------------------------------------------
-- Documentos subidos del seleccionado (formato validado por firma de bytes).
-- validacion = revisión de RRHH sobre el contenido: nace 'pendiente' y RRHH lo
--   marca 'validado' o 'rechazado' (con motivo). El alta exige los documentos
--   obligatorios en 'validado', no solo subidos.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS documentos (
    id             INT UNSIGNED NOT NULL AUTO_INCREMENT,
    id_candidato   INT UNSIGNED NOT NULL,
    id_tipo        INT UNSIGNED NOT NULL,
    nombre_archivo VARCHAR(100) NOT NULL COMMENT 'nombre aleatorio en uploads/documentos/',
    nombre_original VARCHAR(255) NOT NULL,
    mime           VARCHAR(50)  NOT NULL,
    tamano         INT UNSIGNED NOT NULL COMMENT 'bytes',
    subido_por     INT UNSIGNED NOT NULL,
    origen         ENUM('rrhh','candidato') NOT NULL DEFAULT 'rrhh'
                   COMMENT 'quién subió el archivo: RRHH o el candidato por su portal',
    validacion     ENUM('pendiente','validado','rechazado') NOT NULL DEFAULT 'pendiente'
                   COMMENT 'revisión de RRHH sobre el documento',
    validado_por   INT UNSIGNED NULL COMMENT 'RRHH que validó/rechazó',
    validado_fecha DATETIME NULL,
    motivo_validacion VARCHAR(255) NULL COMMENT 'motivo del rechazo',
    fecha_creacion DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (id),
    KEY idx_doc_candidato (id_candidato),
    KEY fk_doc_tipo (id_tipo),
    CONSTRAINT fk_doc_candidato FOREIGN KEY (id_candidato)
        REFERENCES candidatos (id) ON DELETE CASCADE,
    CONSTRAINT fk_doc_tipo FOREIGN KEY (id_tipo)
        REFERENCES documentos_tipos (id) ON DELETE RESTRICT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ----------------------------------------------------------------------------
-- Catálogo de destinatarios de aviso al completar un alta
--
-- `clave` dice QUÉ correo recibe cada quien: cada área pide datos distintos
-- (Nóminas asigna el número de empleado, Sistemas los accesos, Almacén las herramientas),
-- así que el cuerpo se arma por clave — ver sivacCorreosAlta() en
-- includes/alta_avisos.php. `area` es sólo la etiqueta que se muestra.
-- Puede haber VARIAS filas con la misma clave (p. ej. Sistemas son dos personas).
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS notificaciones_destinatarios (
    id     INT UNSIGNED NOT NULL AUTO_INCREMENT,
    clave  VARCHAR(20) NOT NULL DEFAULT '' COMMENT 'nominas|gastos|marketing|sistemas|almacen',
    area   VARCHAR(100) NOT NULL,
    correo VARCHAR(150) NOT NULL,
    activo TINYINT(1) NOT NULL DEFAULT 1,
    PRIMARY KEY (id),
    KEY idx_dest_clave (clave)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ----------------------------------------------------------------------------
-- Notificaciones: BITÁCORA de eventos y de los correos enviados.
-- no_empleado_destino NULL = evento solo de correo externo (candidato/áreas)
--
-- OJO: la CAMPANA no vive aquí. Los avisos a empleados se publican en
-- mess_rrhh.notificacion_historial con sistema = 'sivac', que es la tabla que
-- comparten todos los sistemas del portal y la que lee el badge de loginMaster
-- (ver includes/notificaciones.php). La columna `leida` de esta tabla quedó
-- como histórico: el estado de lectura vive en notificacion_historial.estatus.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS notificaciones (
    id            INT UNSIGNED NOT NULL AUTO_INCREMENT,
    no_empleado_destino INT UNSIGNED NULL,
    id_vacante    INT UNSIGNED NULL,
    id_candidato  INT UNSIGNED NULL,
    evento        VARCHAR(50)  NOT NULL,
    titulo        VARCHAR(200) NOT NULL,
    mensaje       TEXT NULL,
    url           VARCHAR(300) NULL COMMENT 'ruta interna sugerida al hacer clic',
    leida         TINYINT(1) NOT NULL DEFAULT 0,
    correo_enviado TINYINT(1) NOT NULL DEFAULT 0,
    correo_destinatarios VARCHAR(500) NULL,
    correo_error  VARCHAR(255) NULL,
    fecha_creacion DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (id),
    KEY idx_notif_destino_leida (no_empleado_destino, leida),
    KEY idx_notif_candidato (id_candidato)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ----------------------------------------------------------------------------
-- Interruptores de los correos automáticos al CANDIDATO (2026-12-07). RRHH los
-- prende y apaga en Configuración → «Correos al candidato». Una fila por evento
-- de SIVAC_CORREOS_CANDIDATO (includes/notificaciones.php); SIN fila = prendido,
-- así que un correo nuevo nace activo y, si falta la tabla, todo sigue saliendo.
-- Apagado: el correo no sale, la campana del jefe sí, y RRHH ve en ámbar que
-- debe avisarle al candidato por otro medio.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS correos_candidato (
    evento        VARCHAR(50)  NOT NULL,
    activo        TINYINT(1)   NOT NULL DEFAULT 1,
    actualizado_por INT UNSIGNED NULL COMMENT 'RRHH que lo cambió por última vez',
    fecha_actualizacion DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (evento)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Pedido de RRHH 2026-12-07: el correo de entrevista confirmada arranca apagado.
INSERT IGNORE INTO correos_candidato (evento, activo) VALUES ('entrevista_confirmada', 0);

-- ----------------------------------------------------------------------------
-- Accesos de consulta (vista read-only global, p. ej. dirección)
-- ----------------------------------------------------------------------------
-- accesos_consulta SE RETIRÓ el 2026-09-07, junto con la vista que gateaba
-- (embed_consulta.php): nunca llegó a enlazarse en el portal y no la usaba nadie.
-- El único acceso que se concede desde fuera de RRHH es el de la vista de
-- documentos, y vive en mess_rrhh.accesos_especiales (sistema 'NEST', opción
-- 'verDocumentos'), la tabla compartida del ecosistema.
--
-- La tabla vieja NO se borra de las instalaciones que ya existen: dejarla ahí no
-- estorba y conserva el registro de a quién se le había dado acceso.

-- NOTA: los accesos ESPECIALES (como el de ver documentos para el alta de nómina)
-- NO viven aquí. Son la tabla compartida `mess_rrhh.accesos_especiales`, que ya
-- usan loginMaster, activos, entradasEq, incidencias y gestionPersonal, con la
-- forma (sistema, opcion, noEmpleado, estatus). SIVAC los lee con
-- tieneAccesoEspecial() en auth.php y los concede quien administra esa tabla.

-- ----------------------------------------------------------------------------
-- Accesos del portal del candidato (Fase B).
-- Única superficie pública de SIVAC: el candidato entra por portal.php?t=<token>
-- SIN pasar por loginMaster. Desactivar = poner activo=0 (invalida el token).
--
-- SON DOS FACTORES SEPARADOS A PROPÓSITO:
--   · el ENLACE (token) → lo que el candidato recibe por WhatsApp o correo;
--   · la CONTRASEÑA (pass_hash) → 8 caracteres que le dicta RRHH aparte.
-- Detrás del portal están la CURP, el RFC y el NSS del candidato, y el enlace se
-- reenvía, queda en el historial del navegador y en los logs del servidor: por sí
-- solo dejó de ser suficiente (2026-08-14).
--
-- `token_hash` es lo que se compara al entrar (índice único). `token` guarda el
-- mismo valor en claro para que RRHH pueda VOLVER A VER el enlace que ya le
-- compartió al candidato: sin él, la única opción era generar uno nuevo, que
-- invalida el que el candidato ya tenía. Es una decisión consciente (2026-08-12):
-- quien pueda leer la BD ve los enlaces vigentes, que caducan a los 15 días y
-- sólo abren el portal de ese candidato.
--
-- La CONTRASEÑA se compara contra `pass_hash`, y desde el 2026-10-06 se guarda
-- además en claro en `pass`, por la misma razón que el token: que RRHH pueda
-- volver a consultarla en vez de restablecerla. Decisión consciente del usuario:
-- quien lea esta tabla tiene los DOS factores de los accesos vigentes. Al
-- revocar un acceso se borran los dos claros.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS candidato_accesos (
    id           INT UNSIGNED NOT NULL AUTO_INCREMENT,
    id_candidato INT UNSIGNED NOT NULL,
    token_hash   CHAR(64) NOT NULL COMMENT 'hash SHA-256 del token; es lo que se compara al entrar',
    token        CHAR(64) NULL COMMENT 'el mismo token en claro, para poder repetir el enlace; NULL en los accesos anteriores al 2026-08-12',
    pass_hash    VARCHAR(255) NULL COMMENT 'contraseña del portal (password_hash); NULL = enlace anterior al 2026-08-14, abre sin ella',
    pass         VARCHAR(16) NULL COMMENT 'la misma contraseña en claro, para poder volver a consultarla; NULL en las anteriores al 2026-10-06',
    fecha_expira DATETIME NOT NULL,
    activo       TINYINT(1) NOT NULL DEFAULT 1,
    usos         INT UNSIGNED NOT NULL DEFAULT 0,
    ultimo_uso   DATETIME NULL,
    intentos     TINYINT UNSIGNED NOT NULL DEFAULT 0 COMMENT 'intentos fallidos SEGUIDOS de contraseña; acertar los borra',
    bloqueado_hasta DATETIME NULL COMMENT 'bloqueo temporal tras 5 fallos; se cuenta en la fila y no por IP',
    creado_por   INT UNSIGNED NOT NULL,
    fecha_creacion DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (id),
    UNIQUE KEY uq_acceso_token (token_hash),
    KEY idx_acceso_candidato (id_candidato),
    CONSTRAINT fk_acceso_candidato FOREIGN KEY (id_candidato)
        REFERENCES candidatos (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ----------------------------------------------------------------------------
-- Datos fiscales / de alta capturados por el candidato en su portal (1:1).
-- Es el CONTRATO DE ENTREGA hacia gestionPersonal: los nombres de campo espejan
-- el alta de allá para que jalar los datos sea un SELECT directo. SIVAC NUNCA
-- escribe en mess_rrhh: marca listo_para_alta=1 y gestionPersonal jala desde aquí.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS candidatos_datos_alta (
    id_candidato INT UNSIGNED NOT NULL,
    curp         VARCHAR(18)  NULL,
    rfc          VARCHAR(13)  NULL,
    nss          VARCHAR(11)  NULL,
    sexo         ENUM('M','F') NULL,
    fecha_nacimiento DATE NULL,
    tipo_sangre  VARCHAR(15)  NULL,
    no_empleado_asignado VARCHAR(11) NULL COMMENT 'lo decide RRHH; SIVAC no lo sabe',
    correo_corporativo   VARCHAR(150) NULL COMMENT 'lo crea TI; SIVAC no lo sabe',
    listo_para_alta TINYINT(1) NOT NULL DEFAULT 0 COMMENT 'bandera que lee gestionPersonal',
    fecha_listo  DATETIME NULL,
    alta_aplicada TINYINT(1) NOT NULL DEFAULT 0 COMMENT 'gestionPersonal lo marca al dar de alta',
    fecha_alta   DATETIME NULL,
    fecha_actualizacion DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (id_candidato),
    CONSTRAINT fk_datosalta_candidato FOREIGN KEY (id_candidato)
        REFERENCES candidatos (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ============================================================================
-- Datos semilla (INSERT IGNORE — no duplican en re-ejecución)
-- ============================================================================
INSERT IGNORE INTO documentos_tipos (nombre, obligatorio, estatus) VALUES
    ('INE (identificación oficial)', 1, 1),
    ('CURP', 1, 1),
    ('RFC (constancia de situación fiscal)', 1, 1),
    ('NSS (número de seguro social)', 1, 1),
    ('Acta de nacimiento', 1, 1),
    ('Comprobante de domicilio', 1, 1),
    ('Comprobante de estudios', 1, 1),
    ('Carátula de cuenta bancaria', 1, 1),
    ('Fotografía', 0, 1),
    ('Carta de recomendación', 0, 1);

-- Las 5 áreas que se avisan al completar un alta. El CORREO va vacío a
-- propósito: lo carga RRHH desde Configuración → Destinatarios (cada área puede
-- tener más de una persona). Mientras esté vacío, esa área simplemente no recibe
-- el aviso y `completar_alta` lo reporta como pendiente en vez de fallar.
INSERT IGNORE INTO notificaciones_destinatarios (id, clave, area, correo, activo) VALUES
    (1, 'nominas',   'Nóminas',          '', 1),
    (2, 'gastos',    'Cuenta de gastos', '', 1),
    (3, 'marketing', 'Marketing',        '', 1),
    (4, 'sistemas',  'Sistemas',         '', 1),
    (5, 'almacen',   'Almacén',          '', 1);
