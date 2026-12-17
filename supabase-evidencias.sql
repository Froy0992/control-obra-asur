-- v40 (17-dic-2026): Supervisión (coordinador de supervisión y supervisor de obra) ve y sube Evidencias de su obra.
-- El contratista sigue sin ver Evidencias. Ejecutar una sola vez en Supabase > SQL Editor.
drop policy if exists "leer" on registros;
drop policy if exists "crear" on registros;
drop policy if exists "editar" on registros;
create policy "leer" on registros for select to authenticated using (
  es_admin()
  or (mi_rol() in ('contratista','residente','supervision','supervisor') and obra_id = mi_obra()
      and col in ('obras','bitacora','avances','estimaciones','convenios','pendientes','minutas','documentos','conceptos','avconc','ordenes'))
  or (mi_rol() in ('supervision','supervisor') and obra_id = mi_obra() and col = 'evidencias')
  or (col = 'ajustes' and mi_rol() is not null));
create policy "crear" on registros for insert to authenticated with check (
  es_admin()
  or (mi_rol() in ('contratista','residente','supervision','supervisor') and obra_id = mi_obra()
      and (col = 'historial' or (col = 'bitacora' and data->>'estado' = 'cargada')))
  or (mi_rol() in ('supervision','supervisor') and obra_id = mi_obra()
      and (col in ('avances','estimaciones','conceptos','avconc','ordenes','pendientes','evidencias') or (col = 'documentos' and data->>'ordenId' is not null))));
create policy "editar" on registros for update to authenticated
  using (
    es_admin()
    or (mi_rol() in ('contratista','residente','supervision','supervisor') and obra_id = mi_obra() and col = 'bitacora' and data->>'estado' = 'cargada')
    or (mi_rol() in ('supervision','supervisor') and obra_id = mi_obra() and (col in ('avances','estimaciones','conceptos','avconc','ordenes','pendientes','evidencias') or (col = 'documentos' and data->>'ordenId' is not null)))
    or (mi_rol() in ('contratista','residente','supervision','supervisor') and obra_id = mi_obra() and col = 'pendientes'))
  with check (
    es_admin()
    or (mi_rol() in ('contratista','residente','supervision','supervisor') and obra_id = mi_obra() and col = 'bitacora' and data->>'estado' = 'cargada')
    or (mi_rol() in ('supervision','supervisor') and obra_id = mi_obra() and (col in ('avances','estimaciones','conceptos','avconc','ordenes','pendientes','evidencias') or (col = 'documentos' and data->>'ordenId' is not null)))
    or (mi_rol() in ('contratista','residente','supervision','supervisor') and obra_id = mi_obra() and col = 'pendientes'));

