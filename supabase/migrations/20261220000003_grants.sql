-- Permisos de tabla (RLS sigue decidiendo quién puede qué)
grant usage on schema public to anon, authenticated;
grant select on public.categorias, public.grupos, public.productos, public.opciones to anon, authenticated;
grant insert, update, delete on public.categorias, public.grupos, public.productos, public.opciones to authenticated;
grant select, insert, update, delete on public.pedidos, public.pedido_items to authenticated;
grant select on public.admins to authenticated;
grant usage, select on all sequences in schema public to authenticated;
