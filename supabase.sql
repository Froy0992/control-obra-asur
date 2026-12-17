-- =====================================================================
-- Control de Obras · base de datos en Supabase
-- Pega TODO este archivo en Supabase → SQL Editor → New query → Run.
-- Se puede volver a ejecutar sin perder datos.
-- Antes de ejecutar: cambia el correo y el nombre del final (sección 5).
-- =====================================================================

-- 1. Registros de la app (obras, estimaciones, bitácora, pendientes, etc.)
create table if not exists registros(
  id text primary key,
  col text not null,
  obra_id text,
  data jsonb,
  deleted boolean not null default false,
  updated_at timestamptz not null,
  autor text,
  recibido timestamptz not null default now()
);
create index if not exists registros_recibido on registros(recibido);
create or replace function registros_tocar() returns trigger
language plpgsql as $$ begin new.recibido = now(); return new; end $$;
drop trigger if exists t_registros on registros;
create trigger t_registros before insert or update on registros
for each row execute function registros_tocar();
alter table registros enable row level security;

-- 2. Usuarios y puestos (3 niveles)
--   Nivel 1 Infraestructura: gerente (gerente regional), coordinador (coordinador regional)
--   Nivel 2 Supervisión:     supervision (coordinador de supervisión), supervisor (supervisor de obra)
--   Nivel 3 Contratista:     contratista (superintendente de obra), residente (residente de obra)
create table if not exists perfiles(
  email text primary key,
  nombre text not null,
  rol text not null check (rol in ('gerente','coordinador','supervision','supervisor','contratista','residente')),
  obra_id text
);
alter table perfiles enable row level security;
create or replace function mi_rol() returns text language sql stable security definer set search_path = public
as $$ select rol from perfiles where email = lower(auth.jwt()->>'email') $$;
create or replace function mi_obra() returns text language sql stable security definer set search_path = public
as $$ select obra_id from perfiles where email = lower(auth.jwt()->>'email') $$;
create or replace function es_admin() returns boolean language sql stable
as $$ select coalesce(mi_rol() in ('gerente','coordinador'), false) $$;

-- Solo quien tiene un puesto asignado ve la lista; solo nivel 1 la modifica
drop policy if exists "perfiles leer" on perfiles;
create policy "perfiles leer" on perfiles for select to authenticated using (mi_rol() is not null);
drop policy if exists "perfiles admin" on perfiles;
create policy "perfiles admin" on perfiles for all to authenticated using (es_admin()) with check (es_admin());

-- 3. Quién ve y modifica cada registro
drop policy if exists "equipo" on registros;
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

-- 4. Tiempo real y archivos de Documentos
do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and tablename='registros') then
    alter publication supabase_realtime add table registros;
  end if;
end $$;
insert into storage.buckets(id,name,public) values('documentos','documentos',false) on conflict do nothing;
drop policy if exists "documentos equipo" on storage.objects;
create policy "documentos equipo" on storage.objects for all to authenticated
  using (bucket_id='documentos' and mi_rol() is not null)
  with check (bucket_id='documentos' and mi_rol() is not null);

-- 5. Tú como coordinador regional (CAMBIA el correo y el nombre, en minúsculas el correo)
insert into perfiles values ('tu-correo@ejemplo.com','Froylan','coordinador',null)
on conflict (email) do update set rol = 'coordinador', obra_id = null;

-- 6. Avisos con la app cerrada (push): ejecuta también supabase-avisos.sql
