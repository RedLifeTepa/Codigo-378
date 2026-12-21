-- Ajustes generales (logo) + manejo de administradores desde Configuración
create table if not exists public.ajustes (clave text primary key, valor text);
alter table public.ajustes enable row level security;
create policy "ajustes publicos" on public.ajustes for select to anon, authenticated using (true);
create policy "admin ajustes" on public.ajustes for all to authenticated using (public.is_admin()) with check (public.is_admin());
grant select on public.ajustes to anon, authenticated;
grant insert, update, delete on public.ajustes to authenticated;

-- Crea un usuario de correo/contraseña ya confirmado (uso interno)
create or replace function public._crear_usuario(p_email text, p_password text) returns uuid
language plpgsql security definer set search_path = public, extensions as $$
declare uid uuid;
begin
  p_email := lower(trim(p_email));
  select id into uid from auth.users where email = p_email;
  if uid is not null then return uid; end if;
  uid := gen_random_uuid();
  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
    confirmation_token, email_change, email_change_token_new, recovery_token)
  values ('00000000-0000-0000-0000-000000000000', uid, 'authenticated', 'authenticated', p_email,
    extensions.crypt(p_password, extensions.gen_salt('bf')), now(),
    '{"provider":"email","providers":["email"]}', '{}', now(), now(), '', '', '', '');
  insert into auth.identities (id, user_id, provider_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
  values (gen_random_uuid(), uid, uid::text,
    jsonb_build_object('sub', uid::text, 'email', p_email, 'email_verified', true), 'email', now(), now(), now());
  return uid;
end $$;
revoke all on function public._crear_usuario(text, text) from public, anon, authenticated;

create or replace function public.agregar_admin(p_email text, p_password text) returns uuid
language plpgsql security definer set search_path = public as $$
declare uid uuid;
begin
  if not public.is_admin() then raise exception 'Solo un administrador puede agregar administradores'; end if;
  if coalesce(p_email,'') !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Correo no válido'; end if;
  if length(coalesce(p_password,'')) < 6 then raise exception 'La contraseña debe tener al menos 6 caracteres'; end if;
  uid := public._crear_usuario(p_email, p_password);
  insert into public.admins(user_id) values (uid) on conflict do nothing;
  return uid;
end $$;

create or replace function public.quitar_admin(p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Solo un administrador puede quitar administradores'; end if;
  if p_user = auth.uid() then raise exception 'No puedes quitarte a ti mismo'; end if;
  delete from public.admins where user_id = p_user;
  delete from auth.users where id = p_user;
end $$;

create or replace function public.lista_admins() returns table(user_id uuid, email text, soy_yo boolean)
language sql stable security definer set search_path = public as $$
  select a.user_id, u.email::text, a.user_id = auth.uid()
  from public.admins a join auth.users u on u.id = a.user_id
  where public.is_admin() order by a.creado_en $$;

revoke all on function public.agregar_admin(text,text), public.quitar_admin(uuid), public.lista_admins() from public, anon;
grant execute on function public.agregar_admin(text,text), public.quitar_admin(uuid), public.lista_admins() to authenticated;
