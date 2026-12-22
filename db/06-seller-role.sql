create or replace function kupa_internal.is_wine_seller() returns boolean language sql stable security definer set search_path='' as $$ select exists(select 1 from public.kupa_activation a join auth.users u on u.email=a.login_id::text||'@kupa.invalid' where u.id=auth.uid() and a.enabled and a.wine_role='seller' and a.activated_at is not null and u.deleted_at is null) $$;
revoke all on function kupa_internal.is_wine_seller() from public,anon,authenticated;
create or replace function public.kupa_wine_seller_status() returns boolean language sql stable security definer set search_path='' as $$select kupa_internal.is_wine_seller()$$;
create or replace function public.kupa_wine_seller_snapshot() returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if not kupa_internal.is_wine_seller() then raise exception 'אין הרשאת מוכר';end if;
 return (select coalesce(jsonb_agg(jsonb_build_object('id',b.id,'sale',s.name,'name',concat_ws(' ',c.first_name,c.last_name),'phone',coalesce(nullif(c.mobile,''),c.phone),'debt',b.debt,'paid',b.paid,'delivered_count',b.delivered_count,'item_count',b.item_count,'items',(select coalesce(jsonb_agg(jsonb_build_object('product',p.name,'quantity',oi.quantity,'unit',oi.unit)),'[]') from public.kupa_wine_order_items oi join public.kupa_wine_products p on p.id=oi.product_id where oi.order_id=b.id)) order by c.last_name,c.first_name),'[]') from public.kupa_wine_order_balances b join public.kupa_wine_sales s on s.id=b.sale_id join public.kupa_wine_customers c on c.id=b.customer_id where s.status='open' and not b.is_personal);
end $$;
create or replace function public.kupa_wine_seller_pay(p_order uuid) returns numeric language plpgsql security definer set search_path='' as $$
begin
 if not kupa_internal.is_wine_seller() or not exists(select 1 from public.kupa_wine_orders where id=p_order and not is_personal) then raise exception 'אין הרשאה';end if;
 return public.kupa_wine_pay_full(p_order);
end $$;
create or replace function public.kupa_wine_seller_deliver(p_order uuid) returns integer language plpgsql security definer set search_path='' as $$
begin
 if not kupa_internal.is_wine_seller() or not exists(select 1 from public.kupa_wine_orders where id=p_order and not is_personal) then raise exception 'אין הרשאה';end if;
 return public.kupa_wine_deliver_full(p_order,false);
end $$;
revoke all on function public.kupa_wine_seller_status(),public.kupa_wine_seller_snapshot(),public.kupa_wine_seller_pay(uuid),public.kupa_wine_seller_deliver(uuid) from public,anon,authenticated;
grant execute on function public.kupa_wine_seller_status(),public.kupa_wine_seller_snapshot(),public.kupa_wine_seller_pay(uuid),public.kupa_wine_seller_deliver(uuid) to authenticated;