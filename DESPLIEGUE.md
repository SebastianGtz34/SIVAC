# Desplegar / Compartir SIVAC (otro equipo o producción)

> ⚠️ **SIVAC YA ESTÁ EN PRODUCCIÓN** en `messbook.com.mx/SIVAC`, con vacantes y
> candidatos reales. Este documento sirve para dos cosas distintas: montar el
> sistema en OTRO equipo (sección A) y **actualizar el que ya corre** (sección B).
> Son procedimientos diferentes; no los mezcles. Lee primero los ⚠️.

## La BD: un solo archivo
**`database.sql` es el único archivo SQL del proyecto** — esquema completo
(puesto de catálogo, VoBo, practicantes, entrevista del jefe + constancia de la
de RRHH, validación de documentos, región) más los catálogos semilla. Instalar
desde cero = ejecutarlo. No hay scripts de migración ni de datos demo.

```
mysql -u USER -p --default-character-set=utf8mb4 < database.sql
```

### ⚠️ La trampa: reimportar NO actualiza producción
El script es `CREATE TABLE IF NOT EXISTS`, o sea **idempotente pero ciego**: sobre
una base que ya existe no altera nada. Reimportarlo en producción no cambia el
esquema, y borrar la base para reimportar perdería los datos reales.

**Por eso todo cambio de esquema va DOS veces**: se edita `database.sql` (para
las instalaciones nuevas) **y además** se corre el `ALTER` equivalente a mano en
el phpMyAdmin de producción. Ver «Cambios de esquema pendientes» abajo.

**Cómo se ve cuando falta el `ALTER`:** el `INSERT`/`UPDATE` truena con
`Unknown column` o `Field ... doesn't have a default value`, la excepción de
mysqli no se captura y sale **HTTP 500 con cuerpo vacío**, que el JS muestra como
**«error de conexión»**. Ese mensaje casi siempre es esquema desfasado, no red.

**Ojo:** producción corre con `sql_mode` estricto y el WAMP local **no** (su
`sql_mode` global está vacío). Hay errores que allá revientan y aquí pasan
silenciosos — sobre todo columnas `NOT NULL` sin default que el código dejó de
escribir. Para reproducir el comportamiento de producción en local:

```sql
SET SESSION sql_mode='STRICT_TRANS_TABLES';
```

**Código y BD viajan juntos**: el código nuevo contra un esquema viejo truena en
cuanto toca las columnas nuevas.

## ⚠️ Cambios de esquema pendientes en producción
Corre esto en phpMyAdmin **antes o junto con** la subida del código actual:

```sql
-- Retro 4 (12-ago): permite volver a mostrar el enlace del portal en vez de
-- regenerarlo (regenerar invalida el que el candidato ya tiene).
ALTER TABLE candidato_accesos
  ADD COLUMN token CHAR(64) NULL
  COMMENT 'el mismo token en claro, para poder repetir el enlace' AFTER token_hash;

-- Arrastrado del commit 95dce12 (11-ago), "Quitar el sueldo del alta": el código
-- dejó de escribir estas columnas, pero en producción siguen existiendo y
-- sueldo_propuesto es NOT NULL sin default. Sin este DROP, ENVIAR UNA PROPUESTA
-- FALLA en producción (error 1364) aunque en local funcione.
ALTER TABLE propuestas DROP COLUMN sueldo_propuesto;
ALTER TABLE contrataciones DROP COLUMN sueldo;   -- opcional: es NULL-able y no rompe nada

-- Retro 5 (14-ago): contraseña del portal del candidato. SIN ESTO NO SE PUEDE
-- GENERAR NINGÚN ENLACE: el INSERT de sivacGenerarAcceso() escribe pass_hash y
-- truena con "Unknown column". Faltaba también en local hasta el 18-ago.
-- Las filas que ya existan quedan con pass_hash NULL, o sea abriendo sin
-- contraseña: es el comportamiento diseñado para no dejar tirado a nadie a
-- media documentación.
ALTER TABLE candidato_accesos
  ADD COLUMN pass_hash VARCHAR(255) NULL
    COMMENT 'contraseña del portal (password_hash); NULL = enlace anterior al 2026-08-14' AFTER token,
  ADD COLUMN intentos TINYINT UNSIGNED NOT NULL DEFAULT 0
    COMMENT 'intentos fallidos SEGUIDOS de contraseña' AFTER ultimo_uso,
  ADD COLUMN bloqueado_hasta DATETIME NULL
    COMMENT 'bloqueo temporal tras 5 fallos' AFTER intentos;
```

Verificar después con:

```sql
SELECT TABLE_NAME, COLUMN_NAME FROM information_schema.COLUMNS
 WHERE TABLE_SCHEMA = 'mess_sivac'
   AND (COLUMN_NAME LIKE '%sueldo%'
        OR COLUMN_NAME IN ('token','pass_hash','intentos','bloqueado_hasta'));
```
Debe devolver **cuatro** filas, todas de `candidato_accesos` (`token`, `pass_hash`,
`intentos`, `bloqueado_hasta`) y **ninguna** de sueldo.

### Retro PT1 (3-sep): un candidato en varias vacantes
Cada postulación es una fila propia de `candidatos` y se hermanan con esta
columna. Sin ella, «Otra vacante» truena con *Unknown column*:

```sql
ALTER TABLE candidatos
  ADD COLUMN id_origen INT UNSIGNED NULL
    COMMENT 'ficha original si ésta es una postulación copiada; NULL si es la primera' AFTER id_vacante,
  ADD KEY idx_cand_origen (id_origen);
```

> **DEFAULT de `candidatos.estatus`:** resuelto en la retro RRHH del 16-oct (ver
> abajo): el bueno es `enviado_solicitante`, `database.sql` ya lo dice, y el alta
> y la copia escriben el estatus explícitamente, sin depender del default.

### Retro reglamento (6-oct): volver a consultar la contraseña del portal
Sin esta columna **no se puede generar ningún enlace ni restablecer una
contraseña** (el `INSERT`/`UPDATE` truena con *Unknown column*):

```sql
ALTER TABLE candidato_accesos
  ADD COLUMN pass VARCHAR(16) NULL
    COMMENT 'la misma contraseña en claro, para poder volver a consultarla; NULL en las anteriores al 2026-10-06' AFTER pass_hash;
```

Las contraseñas generadas antes quedan sin claro: para que se puedan consultar
hay que restablecerlas una vez desde el diálogo del enlace.

Y para la opción «Ninguna le queda» al confirmar la entrevista (el candidato no
puede en ninguna de las dos fechas del jefe). Sin esto, marcarla truena:

```sql
ALTER TABLE citas
  MODIFY estatus ENUM('pendiente','confirmada','realizada','cancelada','rechazada')
    NOT NULL DEFAULT 'pendiente'
    COMMENT 'rechazada = el candidato no pudo en ninguna de las dos; el jefe propone otras',
  ADD COLUMN fecha_candidato DATETIME NULL
    COMMENT 'otra fecha que pidió el candidato al rechazar las dos (opcional)' AFTER fecha_confirmada;
```

### Retro RRHH (16-oct): se retira «Enviar al solicitante»
RRHH registra al candidato desde la vacante, así que nace ya asignado al jefe
(`enviado_solicitante`), la vacante pasa a «En proceso» y al jefe le llega el
aviso. El botón y el endpoint `enviar_solicitante` desaparecen.

Los candidatos que ya estén en `aspirante` («Capturado») se quedarían sin forma
de llegarle al jefe. Pasarlos una vez, en este orden (el historial y la vacante
leen a los que siguen en `aspirante`):

```sql
INSERT INTO candidatos_historial (id_candidato, estatus_anterior, estatus_nuevo, no_empleado, comentario)
SELECT id, 'aspirante', 'enviado_solicitante', 0, 'Asignado al solicitante al retirar el paso «Enviar al solicitante»'
  FROM candidatos WHERE estatus = 'aspirante';

UPDATE vacantes SET estatus = 'en_proceso'
 WHERE estatus = 'abierta'
   AND id IN (SELECT id_vacante FROM candidatos WHERE estatus = 'aspirante');

UPDATE candidatos SET estatus = 'enviado_solicitante' WHERE estatus = 'aspirante';

-- Alinear el default con database.sql (si ya lo tiene, no cambia nada):
ALTER TABLE candidatos ALTER COLUMN estatus SET DEFAULT 'enviado_solicitante';
```

Estos candidatos no generan campana al jefe (no pasan por el alta): avisarle
por fuera si le cayeron varios de golpe.

La constancia de la entrevista de RRHH ya no se exige al registrar ni al enviar:
como el psicométrico, se captura cuando sea (Candidatos → Editar) y se exige
para enviar la propuesta (o pasar a documentación en prácticas). Antes de subir,
ver quién se toparía con el bloqueo para que RRHH la capture:

```sql
SELECT c.id, TRIM(CONCAT_WS(' ', c.nombre, c.apellidos)) AS nombre, c.estatus, v.folio
  FROM candidatos c JOIN vacantes v ON v.id = c.id_vacante
 WHERE c.estatus IN ('entrevistado','propuesta_expirada')
   AND (c.entrevista_rrhh_fecha IS NULL OR IFNULL(TRIM(c.entrevista_rrhh_resultado),'') = '');
```

### Retro 29-oct: VoBo de los cambios de fecha, comentarios y CV abierto
Sin el `ALTER` de `citas`, **reagendar truena** (el estado `por_aprobar` no
existe) y la ficha deja de pintar el historial de fechas; sin el de `candidatos`,
la pestaña del jefe y la tabla de Candidatos no cargan (*Unknown column
cv_abierto_jefe*); sin la tabla nueva, la ficha abre sin comentarios y comentar
falla.

```sql
ALTER TABLE citas
  MODIFY estatus ENUM('pendiente','confirmada','realizada','cancelada','rechazada','por_aprobar','no_aprobada')
    NOT NULL DEFAULT 'pendiente'
    COMMENT 'rechazada = el candidato no pudo en ninguna; por_aprobar/no_aprobada = cambio del jefe esperando o sin VoBo de RRHH',
  ADD COLUMN vobo_por INT UNSIGNED NULL
    COMMENT 'RRHH que dio o negó el VoBo al cambio de fechas del jefe' AFTER confirmada_por,
  ADD COLUMN vobo_fecha DATETIME NULL AFTER vobo_por,
  ADD COLUMN vobo_motivo VARCHAR(500) NULL
    COMMENT 'por qué RRHH no aprobó el cambio' AFTER vobo_fecha;

ALTER TABLE candidatos
  ADD COLUMN cv_abierto_jefe DATETIME NULL
    COMMENT 'primera vez que el solicitante abrió el CV; NULL = sin abrir' AFTER cv_tamano;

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

ALTER TABLE candidatos
  ADD COLUMN oculto_jefe DATETIME NULL
    COMMENT 'el jefe lo quitó de su pestaña antes del mes; NULL = no' AFTER motivo_descarte;
```

El último `ALTER` (botón «Ocultar» de los descartados en la pestaña del jefe) va
aparte porque se agregó después que los otros tres: si ésos ya se corrieron en
algún lado, éste se corre solo. Sin él, la pestaña del jefe no carga (*Unknown
column oculto_jefe*).

Los CV que el jefe ya abrió antes de subir esto quedan como «sin abrir»: no
había registro. Las citas anteriores quedan sin VoBo (`vobo_*` en NULL) y la
ficha las sigue pintando como «Reagendó la entrevista».

### Correos al candidato: interruptores (7-dic)
RRHH prende y apaga cada correo automático al candidato en Configuración →
«Correos al candidato». «Entrevista confirmada» arranca **apagado** (pedido de
RRHH). Sin la tabla, todos los correos siguen saliendo y la pestaña muestra el
error. Con el nombre de la base delante, como en la sección de abajo:

```sql
CREATE TABLE IF NOT EXISTS mess_sivac.correos_candidato (
    evento        VARCHAR(50)  NOT NULL,
    activo        TINYINT(1)   NOT NULL DEFAULT 1,
    actualizado_por INT UNSIGNED NULL COMMENT 'RRHH que lo cambió por última vez',
    fecha_actualizacion DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (evento)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

INSERT IGNORE INTO mess_sivac.correos_candidato (evento, activo) VALUES ('entrevista_confirmada', 0);
```

### Notas del puesto (3-nov)
Notas generales por vacante (no por candidato), sin opción de «interno»: las
escriben y leen RRHH (Vacantes → «Notas») y el jefe dueño («Notas del puesto»
en su tarjeta). Sin la tabla, las vacantes **sí cargan** (el contador sale en 0)
pero las notas no abren ni se guardan.

Las tablas llevan el nombre de la base delante a propósito: en phpMyAdmin, si la
consulta anterior dejó activa `information_schema`, un `ALTER`/`CREATE` sin él
falla con *#1044 Acceso negado … 'information_schema'*.

```sql
CREATE TABLE IF NOT EXISTS mess_sivac.vacantes_comentarios (
    id            INT UNSIGNED NOT NULL AUTO_INCREMENT,
    id_vacante    INT UNSIGNED NOT NULL,
    no_empleado   INT UNSIGNED NOT NULL COMMENT 'quién lo escribió',
    comentario    TEXT NOT NULL,
    fecha_creacion DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (id),
    KEY idx_coment_vacante (id_vacante),
    CONSTRAINT fk_coment_vacante FOREIGN KEY (id_vacante)
        REFERENCES mess_sivac.vacantes (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
```

### Validación de documentos (17-ago) — comprobar antes de descartarlo
Estas columnas entraron con la retro de validación de documentos y **nunca se
anotaron aquí**, así que no consta si se aplicaron en producción. Comprobar:

```sql
SELECT COLUMN_NAME FROM information_schema.COLUMNS
 WHERE TABLE_SCHEMA = 'mess_sivac' AND TABLE_NAME = 'documentos'
   AND COLUMN_NAME IN ('origen','validacion','validado_por','validado_fecha','motivo_validacion');
```
Deben salir **cinco** filas. Si faltan, correr el `ALTER` equivalente tomando los
tipos de `database.sql` (tabla `documentos`). La consulta de la ficha del
candidato las pide por nombre: sin ellas, `prepare()` devolvía `false` y la ficha
no abría —el `SELECT *` de otras pantallas no lo delata, por eso pasó inadvertido—.

## 🚨 ANTES DE SUBIR: poblar el acceso a NEST o NADIE ENTRA

Desde el 2026-09-07 la puerta de NEST es `mess_rrhh.accesos` con
`sistema = 'divNest'`, la misma tabla del modal «Acceso a sistemas» del portal.
Ya no es el departamento. **Si esa tabla no tiene filas para `divNest`, ni RRHH
puede entrar**: toda página redirige y todo endpoint responde 403.

Correr esto **junto con la subida del código**, no después:

```sql
INSERT INTO mess_rrhh.accesos (noEmpleado, sistema, estatus)
SELECT noEmpleado, 'divNest', 1
  FROM mess_rrhh.usuarios
 WHERE estatus = 1 AND departamento IN (27, 47);
```

Verificar que devuelva al menos las personas de RRHH y BI:

```sql
SELECT a.noEmpleado, u.nombre, a.estatus
  FROM mess_rrhh.accesos a
  LEFT JOIN mess_rrhh.usuarios u ON u.noEmpleado = a.noEmpleado
 WHERE a.sistema = 'divNest';
```

De ahí en adelante los accesos se dan y se quitan desde el modal del portal, igual
que para los otros 16 sistemas. `estatus = 0` revoca sin borrar la fila.

## ⚠️ Lo que NO viaja con el proyecto (hay que crearlo en el destino)
- **`conn.php`** — está *gitignored*. Copiar de `conn.example.php` y poner las
  credenciales MySQL del equipo destino. **Sin esto, nada conecta.**
- **`config_correo.php`** — *gitignored*. Copiar de `config_correo.example.php`
  (SMTP) **en la raíz de SIVAC**, junto a `acciones_cierre.php` — no dentro de
  `includes/`, y con el nombre exacto en minúsculas (Linux distingue).
  El sistema sigue funcionando sin él, pero **ningún correo sale**: propuestas,
  reglamento y los cinco avisos de alta a las áreas se registran en
  `notificaciones` con `correo_error = 'Falta config_correo.php en el servidor.'`
  y nadie los recibe. Pasó en producción el **2026-08-18**: se completó un alta
  real y las cinco áreas nunca se enteraron. Desde el 2026-10-06 el reglamento
  sí se detiene: sólo se marca como enviado si el correo salió, y sin esa marca
  no se puede completar el alta. Eso también aplica en local con `activo => false`;
  para recorrer el alta ahí, usar `redirigir_a`. El PDF que se adjunta
  (`doc/RESUMEN DEL REGLAMENTO INTERIOR DE TRABAJO.pdf`) sí va en el repo.
  Al terminar cualquier actualización, comprobar:
  ```sql
  SELECT correo_enviado, correo_error, fecha_creacion
    FROM notificaciones ORDER BY id DESC LIMIT 5;
  ```
- **`uploads/cv/` y `uploads/documentos/`** — los archivos subidos no están en git.
  Para el demo: colocar tu PDF como **`uploads/cv/cv_demo.pdf`** (y opcional
  `uploads/documentos/doc_demo.pdf`).

## ⚠️ Dependencias del sistema (imprescindibles)
1. **loginMaster**: SIVAC **no tiene login propio**; usa la cookie `noEmpleadoL`
   que emite loginMaster. En el equipo destino debe existir loginMaster y una
   **sesión iniciada como usuario RRHH** (p. ej. el 523). Sin sesión, toda página
   redirige a `../loginMaster/index.php`.
2. **Dos bases de datos**: la app lee `mess_rrhh.usuarios`, `departamento` y
   —desde la retro PT1— también **`mess_rrhh.puesto` y `mess_rrhh.region`**
   (cross-DB). Necesitas **`mess_sivac` Y `mess_rrhh`** en el destino, y que el
   usuario MySQL tenga **SELECT en ambas**. El presentador (523) debe existir en
   `mess_rrhh` con departamento 27 (BI) o 47 (RRHH) para entrar como RRHH.
   > Si el select de puestos del alta de vacante sale **vacío**, es que falta el
   > SELECT sobre `mess_rrhh.puesto` (o no hay puestos con `estatus = 1`).
   > Para demostrar el rol de **jefe/gerente** (requisición con VoBo + dashboard
   > acotado) hace falta un empleado que tenga **subordinados activos** en
   > `mess_rrhh.usuarios.jefe` — el rol se deriva de ahí, no de `tipo_usr`.
3. **Nombre de carpeta = `SIVAC`**: los enlaces de loginMaster son `../SIVAC/`.
4. **Dos archivos de loginMaster (OTRO repo git) que hay que subir aparte:**
   - **`loginMaster/inicio.php`** — la card de SIVAC y la pestaña «Mis Vacantes».
     Su gate `$tieneSivacSolicitante` (jefe con personal a cargo, o dueño de
     alguna vacante) es **gemelo de `puedeSolicitarVacante()` en `auth.php`**: si
     cambia uno cambia el otro, o alguien verá la pestaña con el botón muerto —o
     tendrá el permiso sin puerta por dónde entrar—.
   - **`loginMaster/funcionesGlobales.js`** — el endpoint `sivac`, el ícono y la
     redirección de las notificaciones. **Sin este archivo las notificaciones de
     SIVAC salen, pero el clic no lleva a ningún lado.**

---

## A) Presentar en OTRO equipo con WAMP
1. Copiar la carpeta del proyecto como **`C:\wamp64\www\SIVAC`** (¡sin “3000”!).
2. Copiar también `loginMaster` (con su `inicio.php` ya editado).
3. Crear `conn.php` y `config_correo.php` en el destino.
4. Importar las BDs en el MySQL del destino:
   ```
   mysql -u USER -p --default-character-set=utf8mb4 < database.sql
   ```
   y asegurar que exista `mess_rrhh` con los empleados 523 / 107 / 110.
   > `database.sql` deja la BD **vacía de vacantes y candidatos** (solo esquema y
   > catálogos). Para **presentar con datos**, primero cárgalos en este equipo y
   > lleva el dump: `mysqldump -u USER -p mess_sivac > mess_sivac_full.sql`
   > y en el destino se importa ese dump **en vez de** `database.sql`.
5. Colocar `uploads/cv/cv_demo.pdf`.
6. PHP: extensión **fileinfo** activada; `upload_max_filesize ≥ 10M`,
   `post_max_size ≥ 12M`.
7. Abrir loginMaster, entrar como 523 (RRHH) y abrir la card **SIVAC**
   → `http://localhost/SIVAC/`.

## B) Actualizar producción (cPanel — messbook.com.mx)
Producción **ya existe y tiene datos reales**: esto es una actualización, no una
instalación. `conn.php`, `config_correo.php`, la BD `mess_sivac` y los uploads ya
están en el servidor y **no se tocan**.

1. **Primero la BD**: correr en phpMyAdmin los `ALTER` que traiga el cambio (ver
   «Cambios de esquema pendientes» arriba). Nunca reimportar `database.sql`.
2. **Luego el código**: subir los archivos modificados. Linux distingue
   mayúsculas: la carpeta es **`SIVAC`**.
3. **Y los de loginMaster** si cambiaron (`inicio.php`, `funcionesGlobales.js`):
   son de otro repo y no viajan con SIVAC.
4. **Probar de inmediato** la pantalla que tocó el cambio. Si sale «error de
   conexión», es esquema desfasado: falta un `ALTER`.

**Nunca subir a producción:** `conn.php` ni `config_correo.php` locales (apuntan a
tu MySQL), ni datos de prueba — el `mysqldump` de tu equipo **sí** los trae y es
sólo para presentar en otra máquina.

### Instalación desde cero (sólo si algún día se levanta otro entorno)
Crear `mess_sivac` desde el panel, importar `database.sql` (queda sin vacantes ni
candidatos), crear `conn.php` y `config_correo.php` en el servidor, verificar el
SELECT cross-DB sobre `mess_rrhh` (incluidas `puesto` y `region`) probando el
login RRHH y el alta de vacante, dar permisos de escritura a `uploads/cv/` y
`uploads/documentos/`, y confirmar que el `.htaccess` (deny) da **403** en acceso
directo. Detalle en la sección «Despliegue en cPanel» del `README.md`.

---

## Estado actual
- **En producción** en `messbook.com.mx/SIVAC` con vacantes y candidatos reales.
  **Liberado el 2026-09-01**: terminó la prueba cerrada y se quitaron las dos
  listas blancas hardcodeadas (`SIVAC_EMPLEADOS_TAB` en `auth.php` y
  `$empleadosSivacTab` en `loginMaster/inicio.php`). La pestaña «Mis Vacantes» y
  el permiso de levantar requisición los tiene ahora **cualquier jefe con
  personal a cargo**, más los **dueños de alguna vacante** —de ahí que quien ya
  traía un proceso empezado no lo pierda—.
- El flujo completo está construido: requisición con VoBo, candidatos, entrevista
  del jefe, propuesta, documentación validada por RRHH, portal del candidato con
  acceso por token, alta con avisos por área y notificaciones en la campana del
  portal.
- Desarrollo en `C:\wamp64\www\SIVAC` (el clon duplicado “SIVAC 3000” se eliminó).
  La BD local es de pruebas y **no** refleja producción: úsala para reproducir,
  no para concluir (ojo con el `sql_mode`, ver arriba).
- **Pendiente de aplicar en producción:** los `ALTER` de la sección «Cambios de
  esquema pendientes».
