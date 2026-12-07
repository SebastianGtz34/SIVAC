<?php
require_once 'conn.php';
require_once 'auth.php';
$noEmpSesion = requiereSesionPage();
requiereRRHHPage($conn, $noEmpSesion);
$pageTitle  = 'Configuración';
$menuActivo = 'configuracion';
include 'encabezado.php';
?>
<div class="page-header"><h1><i class="fas fa-cog mr-2 text-primary"></i>Configuración</h1></div>

<ul class="nav nav-tabs mb-3" id="configTabs" role="tablist">
    <li class="nav-item"><a class="nav-link active" data-toggle="tab" href="#tabDocs" role="tab">Tipos de documento</a></li>
    <li class="nav-item"><a class="nav-link" data-toggle="tab" href="#tabDest" role="tab">Notificaciones de alta</a></li>
    <li class="nav-item"><a class="nav-link" data-toggle="tab" href="#tabCorreosCand" role="tab">Correos al candidato</a></li>
</ul>

<div class="tab-content">
    <!-- Tipos de documento -->
    <div class="tab-pane fade show active" id="tabDocs" role="tabpanel">
        <div class="card"><div class="card-body">
            <button class="btn btn-primary btn-sm mb-3" id="btnNuevoTipo"><i class="fas fa-plus mr-1"></i>Nuevo tipo</button>
            <table class="table table-sm" id="tablaTipos">
                <thead><tr><th>Nombre</th><th class="text-center">Obligatorio</th><th class="text-center">Activo</th><th></th></tr></thead>
                <tbody></tbody>
            </table>
        </div></div>
    </div>

    <!-- Destinatarios -->
    <div class="tab-pane fade" id="tabDest" role="tabpanel">
        <div class="card"><div class="card-body">
            <p class="text-muted small">Correos que reciben la notificación cuando se completa un alta (TI, viáticos, teléfono, marketing…).</p>
            <button class="btn btn-primary btn-sm mb-3" id="btnNuevoDest"><i class="fas fa-plus mr-1"></i>Nuevo destinatario</button>
            <table class="table table-sm" id="tablaDest">
                <thead><tr><th>Área</th><th>Correo</th><th class="text-center">Activo</th><th></th></tr></thead>
                <caption class="small text-muted">Un área puede tener varias personas: agrega una fila por cada una con la misma notificación.</caption>
                <tbody></tbody>
            </table>
        </div></div>
    </div>

    <!-- Correos automáticos al candidato (2026-12-07): un interruptor por correo.
         Apagado, el correo no sale pero la campana del jefe sí, y al hacer la
         acción RRHH ve en ámbar que tiene que avisarle por otro medio. -->
    <div class="tab-pane fade" id="tabCorreosCand" role="tabpanel">
        <div class="card"><div class="card-body">
            <p class="text-muted small mb-3">
                Correos que NEST le manda solo al candidato. Si apagas uno, la acción se hace igual
                y al jefe le sigue llegando su aviso, pero <strong>al candidato tendrás que avisarle
                por otro medio</strong> (te lo recuerda el mensaje en amarillo).
            </p>
            <div id="listaCorreosCand"></div>
        </div></div>
    </div>

    <!-- Los accesos de consulta y de documentos se conceden en Messbook, en
         mess_rrhh.accesos_especiales (sistema 'NEST'), no desde aquí. -->
</div>

<!-- Modal tipo -->
<div class="modal fade" id="modalTipo" tabindex="-1" role="dialog">
  <div class="modal-dialog" role="document"><div class="modal-content">
    <form id="formTipo">
      <div class="modal-header"><h5 class="modal-title">Tipo de documento</h5>
        <button type="button" class="close" data-dismiss="modal">&times;</button></div>
      <div class="modal-body">
        <input type="hidden" id="tipo_id">
        <div class="form-group"><label>Nombre *</label><input type="text" class="form-control" id="tipo_nombre" required></div>
        <div class="form-check"><input type="checkbox" class="form-check-input" id="tipo_obligatorio"><label class="form-check-label" for="tipo_obligatorio">Obligatorio</label></div>
        <div class="form-check"><input type="checkbox" class="form-check-input" id="tipo_activo" checked><label class="form-check-label" for="tipo_activo">Activo</label></div>
      </div>
      <div class="modal-footer"><button type="button" class="btn btn-secondary" data-dismiss="modal">Cancelar</button><button type="submit" class="btn btn-primary">Guardar</button></div>
    </form>
  </div></div>
</div>

<!-- Modal destinatario -->
<div class="modal fade" id="modalDest" tabindex="-1" role="dialog">
  <div class="modal-dialog" role="document"><div class="modal-content">
    <form id="formDest">
      <div class="modal-header"><h5 class="modal-title">Destinatario de notificación</h5>
        <button type="button" class="close" data-dismiss="modal">&times;</button></div>
      <div class="modal-body">
        <input type="hidden" id="dest_id">
        <!-- La clave decide QUÉ correo recibe: cada área del alta pide datos
             distintos. Puede haber varias personas con la misma clave. -->
        <div class="form-group"><label>Notificación que recibe *</label>
          <select class="form-control" id="dest_clave" required>
            <option value="nominas">Nóminas — número de empleado y datos personales</option>
            <option value="gastos">Cuenta de gastos — viáticos y celular</option>
            <option value="marketing">Marketing — difusión</option>
            <option value="sistemas">Sistemas — correo, SCOT y equipo</option>
            <option value="almacen">Almacén — herramientas</option>
          </select>
        </div>
        <div class="form-group"><label>Área *</label><input type="text" class="form-control" id="dest_area" required>
          <small class="form-text text-muted">Sólo la etiqueta que se muestra en pantalla.</small></div>
        <div class="form-group"><label>Correo *</label><input type="email" class="form-control" id="dest_correo" required></div>
        <div class="form-check"><input type="checkbox" class="form-check-input" id="dest_activo" checked><label class="form-check-label" for="dest_activo">Activo</label></div>
      </div>
      <div class="modal-footer"><button type="button" class="btn btn-secondary" data-dismiss="modal">Cancelar</button><button type="submit" class="btn btn-primary">Guardar</button></div>
    </form>
  </div></div>
</div>

<?php include 'pie.php'; ?>
<script src="<?= sivacAsset('js/configuracion.js') ?>"></script>
