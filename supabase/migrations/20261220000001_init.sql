-- Código 378 · Esquema inicial para Supabase
-- Menú (categorías, grupos con foto, productos, opciones) + pedidos.

create extension if not exists pgcrypto;

-- ===== MENÚ =====
create table public.categorias (
  id          smallserial primary key,
  nombre      text not null unique,
  orden       smallint not null default 0,
  activa      boolean not null default true
);

-- Cada categoría tiene uno o más grupos con su foto (ej. Dogos: dogos + papas)
create table public.grupos (
  id            smallserial primary key,
  categoria_id  smallint not null references public.categorias(id) on delete cascade,
  clave         text not null unique,          -- lonche, sub, burger, dogo, papas...
  prefijo       text,                          -- "Lonche", "Sub", "Hamburguesa"... (para el nombre en el pedido)
  foto_url      text,                          -- Supabase Storage (bucket "menu")
  orden         smallint not null default 0
);

create table public.productos (
  id           serial primary key,
  grupo_id     smallint not null references public.grupos(id) on delete cascade,
  nombre       text not null,
  descripcion  text,
  precio       numeric(10,2),                 -- null = "Por confirmar" (postres)
  foto_url     text,                          -- miniatura del producto (opcional)
  disponible   boolean not null default true,  -- false = Agotado (no se muestra)
  orden        smallint not null default 0,
  creado_en    timestamptz not null default now(),
  actualizado_en timestamptz not null default now()
);

-- Opciones de preparación (ej. Pollo: A la plancha / Milanesa / Plancha y milanesa)
create table public.opciones (
  id           serial primary key,
  producto_id  int not null references public.productos(id) on delete cascade,
  titulo       text not null,                 -- "Preparación"
  valor        text not null,
  extra        numeric(10,2) not null default 0,
  orden        smallint not null default 0
);

-- ===== PEDIDOS =====
create type public.tipo_entrega as enum ('recoger','domicilio','comer_ahi');
create type public.estado_pedido as enum ('nuevo','confirmado','preparando','listo','en_camino','entregado','cancelado');

create table public.pedidos (
  id            uuid primary key default gen_random_uuid(),
  folio         bigint generated always as identity unique,
  nombre        text not null,
  telefono      text,
  tipo_entrega  public.tipo_entrega not null default 'recoger',
  direccion     text,
  nota          text,
  forma_pago    text,
  total         numeric(10,2) not null default 0,
  por_confirmar boolean not null default false,  -- trae artículos sin precio
  estado        public.estado_pedido not null default 'nuevo',
  creado_en     timestamptz not null default now(),
  actualizado_en timestamptz not null default now(),
  constraint dir_si_domicilio check (tipo_entrega <> 'domicilio' or coalesce(trim(direccion),'') <> '')
);

create table public.pedido_items (
  id              bigserial primary key,
  pedido_id       uuid not null references public.pedidos(id) on delete cascade,
  producto_id     int references public.productos(id) on delete set null,
  nombre          text not null,             -- copia del nombre al momento del pedido
  opcion          text,
  cantidad        int not null check (cantidad > 0),
  precio_unitario numeric(10,2),             -- copia del precio al momento del pedido
  comentario      text
);

create index on public.productos (grupo_id, orden);
create index on public.pedidos (estado, creado_en desc);
create index on public.pedido_items (pedido_id);

-- updated_at automático
create or replace function public.tocar_actualizado() returns trigger language plpgsql as $$
begin new.actualizado_en = now(); return new; end $$;
create trigger t_prod before update on public.productos for each row execute function public.tocar_actualizado();
create trigger t_ped  before update on public.pedidos   for each row execute function public.tocar_actualizado();

-- ===== Vista del menú para la app =====
create or replace view public.menu as
select c.id categoria_id, c.nombre categoria, c.orden cat_orden,
       g.id grupo_id, g.clave, g.prefijo, g.foto_url, g.orden grupo_orden,
       p.id producto_id, p.nombre, p.descripcion, p.precio, p.foto_url producto_foto, p.orden,
       coalesce((select jsonb_agg(jsonb_build_object('titulo',o.titulo,'valor',o.valor,'extra',o.extra) order by o.orden)
                 from public.opciones o where o.producto_id = p.id), '[]') opciones
from public.categorias c
join public.grupos g on g.categoria_id = c.id
join public.productos p on p.grupo_id = g.id
where c.activa and p.disponible
order by c.orden, g.orden, p.orden;

-- ===== Crear pedido (el precio y el total se calculan en el servidor) =====
-- items: [{"producto_id":1,"cantidad":2,"opcion":"Milanesa","comentario":"sin cebolla"}]
create or replace function public.crear_pedido(
  p_nombre text, p_tipo public.tipo_entrega, p_direccion text, p_nota text,
  p_telefono text, p_items jsonb
) returns table (id uuid, folio bigint, total numeric, por_confirmar boolean)
language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_total numeric := 0; v_pc boolean := false; it jsonb; pr record;
begin
  if coalesce(trim(p_nombre),'') = '' then raise exception 'Falta el nombre'; end if;
  if jsonb_array_length(coalesce(p_items,'[]')) = 0 then raise exception 'El pedido está vacío'; end if;
  insert into pedidos(nombre, telefono, tipo_entrega, direccion, nota)
    values (trim(p_nombre), p_telefono, p_tipo, p_direccion, p_nota) returning pedidos.id into v_id;
  for it in select * from jsonb_array_elements(p_items) loop
    select p.id, coalesce(prefijo || ': ','') || p.nombre nombre, p.precio into pr
      from productos p join grupos g on g.id = p.grupo_id
      where p.id = (it->>'producto_id')::int and p.disponible;
    if not found then raise exception 'Producto no disponible: %', it->>'producto_id'; end if;
    insert into pedido_items(pedido_id, producto_id, nombre, opcion, cantidad, precio_unitario, comentario)
      values (v_id, pr.id, pr.nombre, it->>'opcion', greatest(1,(it->>'cantidad')::int), pr.precio, it->>'comentario');
    if pr.precio is null then v_pc := true;
    else v_total := v_total + pr.precio * greatest(1,(it->>'cantidad')::int); end if;
  end loop;
  update pedidos set total = v_total, por_confirmar = v_pc where pedidos.id = v_id;
  return query select v_id, p2.folio, v_total, v_pc from pedidos p2 where p2.id = v_id;
end $$;

-- ===== Seguridad (RLS) =====
alter table public.categorias   enable row level security;
alter table public.grupos       enable row level security;
alter table public.productos    enable row level security;
alter table public.opciones     enable row level security;
alter table public.pedidos      enable row level security;
alter table public.pedido_items enable row level security;

-- Cualquiera puede ver el menú
create policy "menu publico" on public.categorias for select using (true);
create policy "menu publico" on public.grupos     for select using (true);
create policy "menu publico" on public.productos  for select using (true);
create policy "menu publico" on public.opciones   for select using (true);

-- Solo el personal (usuarios con sesión) administra menú y pedidos
create policy "staff menu"  on public.categorias   for all to authenticated using (true) with check (true);
create policy "staff menu"  on public.grupos       for all to authenticated using (true) with check (true);
create policy "staff menu"  on public.productos    for all to authenticated using (true) with check (true);
create policy "staff menu"  on public.opciones     for all to authenticated using (true) with check (true);
create policy "staff pedidos" on public.pedidos      for all to authenticated using (true) with check (true);
create policy "staff pedidos" on public.pedido_items for all to authenticated using (true) with check (true);

-- Los clientes (anon) solo crean pedidos vía la función
grant execute on function public.crear_pedido to anon, authenticated;
grant select on public.menu to anon, authenticated;

-- Pedidos en tiempo real para la pantalla de cocina
alter publication supabase_realtime add table public.pedidos;

-- ===== Fotos del menú (Storage) =====
insert into storage.buckets (id, name, public) values ('menu','menu', true) on conflict do nothing;
create policy "fotos menu publicas" on storage.objects for select using (bucket_id = 'menu');
create policy "staff sube fotos" on storage.objects for insert to authenticated with check (bucket_id = 'menu');
create policy "staff cambia fotos" on storage.objects for update to authenticated using (bucket_id = 'menu');
create policy "staff borra fotos" on storage.objects for delete to authenticated using (bucket_id = 'menu');
