-- Código 378 · Administrador para Configuración + fotos por link de Drive

create table if not exists public.admins (
  user_id   uuid primary key references auth.users(id) on delete cascade,
  creado_en timestamptz not null default now()
);
alter table public.admins enable row level security;
create policy "admin se ve" on public.admins for select to authenticated using (user_id = auth.uid());

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.admins where user_id = auth.uid()) $$;

create or replace function public.hay_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.admins) $$;

grant execute on function public.is_admin() to anon, authenticated;
grant execute on function public.hay_admin() to anon, authenticated;

-- El PRIMER usuario que se registre queda como administrador (y confirmado). Los demás no tienen permisos.
create or replace function public.confirmar_primer_admin() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from public.admins) then
    new.email_confirmed_at := coalesce(new.email_confirmed_at, now());
  end if;
  return new;
end $$;
create or replace function public.primer_admin() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from public.admins) then
    insert into public.admins(user_id) values (new.id);
  end if;
  return new;
end $$;
drop trigger if exists t_confirmar_primer_admin on auth.users;
create trigger t_confirmar_primer_admin before insert on auth.users for each row execute function public.confirmar_primer_admin();
drop trigger if exists t_primer_admin on auth.users;
create trigger t_primer_admin after insert on auth.users for each row execute function public.primer_admin();

-- Solo administradores editan (antes: cualquier usuario con sesión)
drop policy if exists "staff menu" on public.categorias;
drop policy if exists "staff menu" on public.grupos;
drop policy if exists "staff menu" on public.productos;
drop policy if exists "staff menu" on public.opciones;
drop policy if exists "staff pedidos" on public.pedidos;
drop policy if exists "staff pedidos" on public.pedido_items;
create policy "admin menu" on public.categorias   for all to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "admin menu" on public.grupos       for all to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "admin menu" on public.productos    for all to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "admin menu" on public.opciones     for all to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "admin pedidos" on public.pedidos      for all to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "admin pedidos" on public.pedido_items for all to authenticated using (public.is_admin()) with check (public.is_admin());

drop policy if exists "staff sube fotos" on storage.objects;
drop policy if exists "staff cambia fotos" on storage.objects;
drop policy if exists "staff borra fotos" on storage.objects;
create policy "admin sube fotos"   on storage.objects for insert to authenticated with check (bucket_id = 'menu' and public.is_admin());
create policy "admin cambia fotos" on storage.objects for update to authenticated using (bucket_id = 'menu' and public.is_admin());
create policy "admin borra fotos"  on storage.objects for delete to authenticated using (bucket_id = 'menu' and public.is_admin());

-- Fotos: ahora son links de Google Drive (vacío = foto original incluida en la página)
update public.grupos set foto_url = null where foto_url like 'menu/%';
