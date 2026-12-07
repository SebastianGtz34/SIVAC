/* configuracion.js — Catálogos de NEST (RRHH). */
$(function () {
    var URL = 'acciones_configuracion.php';

    /* ---- Tipos de documento ---- */
    function cargarTipos() {
        ajaxPost(URL, { accion: 'listar_tipos' }, function (err, res) {
            var $b = $('#tablaTipos tbody').empty();
            if (err || !res || !res.success) return;
            res.data.forEach(function (t) {
                $b.append('<tr><td>' + escHtml(t.nombre) + '</td>'
                    + '<td class="text-center">' + (parseInt(t.obligatorio) ? '<i class="fas fa-check text-success"></i>' : '—') + '</td>'
                    + '<td class="text-center">' + (parseInt(t.activo) ? '<span class="badge badge-success">Sí</span>' : '<span class="badge badge-secondary">No</span>') + '</td>'
                    + '<td class="text-right"><button class="btn btn-sm btn-outline-secondary btnEditTipo" data-t=\'' + JSON.stringify(t) + '\'><i class="fas fa-edit"></i></button></td></tr>');
            });
        });
    }
    $('#btnNuevoTipo').on('click', function () {
        $('#formTipo')[0].reset(); $('#tipo_id').val(''); $('#tipo_activo').prop('checked', true); $('#modalTipo').modal('show');
    });
    $('#tablaTipos').on('click', '.btnEditTipo', function () {
        var t = $(this).data('t');
        $('#tipo_id').val(t.id); $('#tipo_nombre').val(t.nombre);
        $('#tipo_obligatorio').prop('checked', parseInt(t.obligatorio) === 1);
        $('#tipo_activo').prop('checked', parseInt(t.activo) === 1);
        $('#modalTipo').modal('show');
    });
    $('#formTipo').on('submit', function (e) {
        e.preventDefault();
        ajaxPost(URL, {
            accion: 'guardar_tipo', id: $('#tipo_id').val(), nombre: $('#tipo_nombre').val(),
            obligatorio: $('#tipo_obligatorio').prop('checked') ? 1 : 0,
            activo: $('#tipo_activo').prop('checked') ? 1 : 0
        }, function (err, res) {
            if (res && res.success) { $('#modalTipo').modal('hide'); mostrarToast(res.message, 'success'); cargarTipos(); }
            else { mostrarToast((res && res.message) || 'Error.', 'error'); }
        });
    });

    /* ---- Destinatarios ---- */
    function cargarDest() {
        ajaxPost(URL, { accion: 'listar_destinatarios' }, function (err, res) {
            var $b = $('#tablaDest tbody').empty();
            if (err || !res || !res.success) return;
            res.data.forEach(function (d) {
                // Un área sin correo es una que nunca va a recibir su aviso: se
                // marca, porque desde la pantalla del alta sólo se ve deshabilitada.
                var correo = d.correo
                    ? escHtml(d.correo)
                    : '<span class="text-danger"><i class="fas fa-exclamation-triangle mr-1"></i>sin cargar</span>';
                $b.append('<tr><td>' + escHtml(d.area) + '</td><td>' + correo + '</td>'
                    + '<td class="text-center">' + (parseInt(d.activo) ? '<span class="badge badge-success">Sí</span>' : '<span class="badge badge-secondary">No</span>') + '</td>'
                    + '<td class="text-right"><button class="btn btn-sm btn-outline-secondary btnEditDest" data-d=\'' + JSON.stringify(d) + '\'><i class="fas fa-edit"></i></button> '
                    + '<button class="btn btn-sm btn-outline-danger btnDelDest" data-id="' + d.id + '"><i class="fas fa-trash"></i></button></td></tr>');
            });
        });
    }
    $('#btnNuevoDest').on('click', function () {
        $('#formDest')[0].reset(); $('#dest_id').val(''); $('#dest_activo').prop('checked', true); $('#modalDest').modal('show');
    });
    $('#tablaDest').on('click', '.btnEditDest', function () {
        var d = $(this).data('d');
        $('#dest_id').val(d.id); $('#dest_clave').val(d.clave || 'nominas');
        $('#dest_area').val(d.area); $('#dest_correo').val(d.correo);
        $('#dest_activo').prop('checked', parseInt(d.activo) === 1); $('#modalDest').modal('show');
    });
    // El área es sólo la etiqueta: se propone la del aviso elegido para no
    // teclearla, pero se puede cambiar (p. ej. "Nóminas — Gisela").
    $('#dest_clave').on('change', function () {
        if ($('#dest_id').val()) return;                    // editando: no pisar lo que ya hay
        $('#dest_area').val($(this).find('option:selected').text().split('—')[0].trim());
    });
    $('#tablaDest').on('click', '.btnDelDest', function () {
        var id = $(this).data('id');
        confirmarAccion('¿Eliminar este destinatario?', function () {
            ajaxPost(URL, { accion: 'eliminar_destinatario', id: id }, function (err, res) {
                if (res && res.success) { mostrarToast(res.message, 'success'); cargarDest(); }
            });
        });
    });
    $('#formDest').on('submit', function (e) {
        e.preventDefault();
        ajaxPost(URL, {
            accion: 'guardar_destinatario', id: $('#dest_id').val(), clave: $('#dest_clave').val(),
            area: $('#dest_area').val(), correo: $('#dest_correo').val(),
            activo: $('#dest_activo').prop('checked') ? 1 : 0
        }, function (err, res) {
            if (res && res.success) { $('#modalDest').modal('hide'); mostrarToast(res.message, 'success'); cargarDest(); }
            else { mostrarToast((res && res.message) || 'Error.', 'error'); }
        });
    });

    /* ---- Correos automáticos al candidato (2026-12-07) ---- */
    function cargarCorreosCand() {
        ajaxPost(URL, { accion: 'listar_correos_candidato' }, function (err, res, xhr) {
            var $l = $('#listaCorreosCand').empty();
            if (!res || !res.success) {
                $l.html('<p class="text-danger small mb-0">' + escHtml((res && res.message) || sivacMensajeErrorAjax(xhr)) + '</p>');
                return;
            }
            res.data.forEach(function (c) {
                var on = parseInt(c.activo, 10) === 1;
                var idSw = 'swCorreo_' + c.evento;
                var quien = c.actualizado_nombre
                    ? '<div class="small text-muted">Último cambio: ' + escHtml(c.actualizado_nombre)
                        + (c.fecha_actualizacion ? ' · ' + formatearFecha(c.fecha_actualizacion) : '') + '</div>'
                    : '';
                $l.append('<div class="d-flex align-items-start justify-content-between border-bottom py-2">'
                    + '<div class="pr-3"><div class="font-weight-bold">' + escHtml(c.nombre) + '</div>'
                    + '<div class="small text-muted">' + escHtml(c.cuando) + '</div>' + quien + '</div>'
                    + '<div class="custom-control custom-switch text-nowrap pt-1">'
                    + '<input type="checkbox" class="custom-control-input swCorreoCand" id="' + escHtml(idSw) + '"'
                    + ' data-evento="' + escHtml(c.evento) + '"' + (on ? ' checked' : '') + '>'
                    + '<label class="custom-control-label" for="' + escHtml(idSw) + '">' + (on ? 'Se envía' : 'Apagado') + '</label>'
                    + '</div></div>');
            });
        });
    }
    $('#listaCorreosCand').on('change', '.swCorreoCand', function () {
        var $sw = $(this).prop('disabled', true);
        var activo = $sw.prop('checked');
        ajaxPost(URL, { accion: 'guardar_correo_candidato', evento: $sw.data('evento'), activo: activo ? 1 : 0 }, function (err, res, xhr) {
            if (res && res.success) {
                mostrarToast(res.message, activo ? 'success' : 'warning');
                cargarCorreosCand();
            } else {
                // No se guardó: el interruptor regresa a como estaba.
                $sw.prop('checked', !activo).prop('disabled', false);
                mostrarToast((res && res.message) || sivacMensajeErrorAjax(xhr), 'error');
            }
        });
    });

    // Los accesos de consulta y de documentos se conceden en Messbook
    // (mess_rrhh.accesos_especiales), así que esta pantalla ya no los administra.

    cargarTipos(); cargarDest(); cargarCorreosCand();
});
