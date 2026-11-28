-- =====================================================================
-- Control de Obras · avisos con la app cerrada (push)
-- Pega TODO este archivo en Supabase → SQL Editor → New query → Run.
-- Se puede volver a ejecutar sin perder datos.
-- =====================================================================

-- Teléfonos que activaron avisos (uno por navegador)
create table if not exists push_subs(
  endpoint text primary key,
  email text not null,
  sub jsonb not null,
  creado timestamptz not null default now()
);
create index if not exists push_subs_email on push_subs(email);
alter table push_subs enable row level security;

-- Registrar o quitar el teléfono propio (solo usuarios con puesto)
create or replace function registrar_push(p_endpoint text, p_sub jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if mi_rol() is null then raise exception 'sin puesto'; end if;
  insert into push_subs(endpoint, email, sub) values (p_endpoint, lower(auth.jwt()->>'email'), p_sub)
  on conflict (endpoint) do update set email = excluded.email, sub = excluded.sub, creado = now();
end $$;
revoke all on function registrar_push(text, jsonb) from public, anon;
grant execute on function registrar_push(text, jsonb) to authenticated;

-- Llaves de envío y avisos ya mandados: solo la función del servidor las usa
create table if not exists push_vapid(id int primary key, llaves jsonb not null);
alter table push_vapid enable row level security;
create table if not exists avisos_enviados(clave text primary key, enviado timestamptz not null default now());
alter table avisos_enviados enable row level security;
