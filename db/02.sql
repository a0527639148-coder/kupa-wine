create view public.kupa_wine_order_balances with (security_invoker=true) as
select o.id,o.sale_id,o.customer_id,o.external_order_id,o.is_personal,o.notes,
 coalesce(i.total,0)::numeric(12,2) as original_price,
 coalesce(s.total,0)::numeric(12,2) as subsidy,
 (coalesce(i.total,0)-coalesce(s.total,0))::numeric(12,2) as customer_due,
 coalesce(c.paid,0)::numeric(12,2) as paid,
 (coalesce(i.total,0)-coalesce(s.total,0)-coalesce(c.paid,0))::numeric(12,2) as debt,
 coalesce(s.total,0)-coalesce(s.received,0) as funding_debt,
 coalesce(i.item_count,0) as item_count,
 coalesce(i.delivered_count,0) as delivered_count
from public.kupa_wine_orders o
left join lateral (
 select sum(round(oi.quantity*oi.unit_price,2)) total,count(*) item_count,
 count(*) filter(where oi.quantity <= coalesce((select sum(case sm.movement_type when 'delivered' then sm.quantity else -sm.quantity end) from public.kupa_wine_stock_movements sm where sm.item_id=oi.id and sm.movement_type in ('delivered','returned_customer')),0)) delivered_count
 from public.kupa_wine_order_items oi where oi.order_id=o.id
) i on true
left join lateral (select sum(s.amount) total,sum(coalesce((select sum(cm.amount) from public.kupa_wine_cash_movements cm where cm.subsidy_id=s.id and cm.movement_type in ('donor_in','personal_subsidy_in','kupa_subsidy_in')),0)) received from public.kupa_wine_subsidies s where s.order_id=o.id) s on true
left join lateral (select sum(case cm.movement_type when 'customer_refund_out' then -cm.amount else cm.amount end) paid from public.kupa_wine_cash_movements cm where cm.order_id=o.id and cm.movement_type in ('customer_in','personal_purchase_in','customer_refund_out')) c on true;
create view public.kupa_wine_cash_summary with (security_invoker=true) as
select sale_id,movement_type,sum(amount) total from public.kupa_wine_cash_movements group by sale_id,movement_type;
revoke all on public.kupa_wine_order_balances,public.kupa_wine_cash_summary from public,anon,authenticated;
grant select on public.kupa_wine_order_balances,public.kupa_wine_cash_summary to authenticated;

create function public.kupa_wine_check_movement() returns trigger
language plpgsql security invoker set search_path=public,pg_catalog as $$
declare s public.kupa_wine_sales%rowtype; b public.kupa_wine_order_balances%rowtype; sub public.kupa_wine_subsidies%rowtype; received numeric; item public.kupa_wine_order_items%rowtype; qty numeric; physical numeric;
begin
 select * into s from public.kupa_wine_sales where id=new.sale_id for update;
 if not found or s.status<>'open' then raise exception 'Sale must be open'; end if;
 if tg_table_name='kupa_wine_cash_movements' then
  if new.movement_type in ('customer_in','personal_purchase_in','customer_refund_out') then
   select * into b from public.kupa_wine_order_balances where id=new.order_id;
   if not found then raise exception 'Order not found'; end if;
   if new.movement_type='customer_refund_out' and new.amount>b.paid then raise exception 'Refund exceeds payment'; end if;
   if new.movement_type in ('customer_in','personal_purchase_in') and new.amount>b.debt then raise exception 'Payment exceeds customer debt'; end if;
   if (new.movement_type='personal_purchase_in' and not b.is_personal) or (new.movement_type='customer_in' and b.is_personal) then raise exception 'Incorrect payment category'; end if;
  elsif new.movement_type in ('donor_in','personal_subsidy_in','kupa_subsidy_in') then
   select * into sub from public.kupa_wine_subsidies where id=new.subsidy_id;
   if not found or (new.movement_type='donor_in' and sub.category<>'green') or (new.movement_type='personal_subsidy_in' and sub.category<>'orange') or (new.movement_type='kupa_subsidy_in' and sub.category<>'yellow') then raise exception 'Incorrect funding category'; end if;
   if new.order_id is not null and new.order_id<>sub.order_id then raise exception 'Funding order mismatch'; end if;
   select coalesce(sum(amount),0) into received from public.kupa_wine_cash_movements where subsidy_id=sub.id and movement_type in ('donor_in','personal_subsidy_in','kupa_subsidy_in');
   if received+new.amount>sub.amount then raise exception 'Funding receipt exceeds commitment'; end if;
  elsif new.order_id is not null or new.subsidy_id is not null then raise exception 'Unexpected order or funding reference';
  end if;
 elsif tg_table_name='kupa_wine_subsidies' then
  select * into b from public.kupa_wine_order_balances where id=new.order_id;
  if not found or new.amount>b.debt then raise exception 'Subsidy exceeds unpaid customer balance'; end if;
 elsif tg_table_name='kupa_wine_stock_movements' then
  if new.movement_type in ('delivered','returned_customer') then
   select * into item from public.kupa_wine_order_items where id=new.item_id;
   if not found or item.unit<>new.unit then raise exception 'Delivery unit must match order item'; end if;
   select coalesce(sum(case movement_type when 'delivered' then quantity else -quantity end),0) into qty from public.kupa_wine_stock_movements where item_id=item.id and movement_type in ('delivered','returned_customer');
   if new.movement_type='delivered' then
    if qty+new.quantity>item.quantity then raise exception 'Delivery exceeds ordered quantity'; end if;
    select * into b from public.kupa_wine_order_balances where id=item.order_id;
    if b.debt>0 and not new.unpaid_approved then raise exception 'Unpaid delivery requires approval'; end if;
   elsif new.quantity>qty then raise exception 'Return exceeds delivered quantity'; end if;
  end if;
  if new.movement_type in ('delivered','returned_supplier','adjustment_out') then
   -- Convert all physical quantities to bottles or units; unknown carton size blocks cross-unit stock actions.
   with pr as (select bottles_per_case from public.kupa_wine_sale_prices where sale_id=new.sale_id and product_id=new.product_id)
   select coalesce(sum(case m.movement_type when 'received' then 1 when 'returned_customer' then 1 when 'adjustment_in' then 1 else -1 end * m.quantity * case when m.unit=new.unit then 1 when m.unit='case' and new.unit='bottle' then pr.bottles_per_case when m.unit='bottle' and new.unit='case' then 1.0/pr.bottles_per_case else null end),0)
   into physical from public.kupa_wine_stock_movements m cross join pr where m.sale_id=new.sale_id and m.product_id=new.product_id and m.movement_type<>'supplier_order';
   if exists(select 1 from public.kupa_wine_stock_movements m join public.kupa_wine_sale_prices pr on pr.sale_id=m.sale_id and pr.product_id=m.product_id where m.sale_id=new.sale_id and m.product_id=new.product_id and m.movement_type<>'supplier_order' and m.unit<>new.unit and (pr.bottles_per_case is null or m.unit='unit' or new.unit='unit')) then raise exception 'Incompatible stock units or missing carton size'; end if;
   if physical<new.quantity then raise exception 'Insufficient physical stock'; end if;
  end if;
 end if;
 return new;
end $$;
create trigger kupa_wine_cash_guard before insert on public.kupa_wine_cash_movements for each row execute function public.kupa_wine_check_movement();
create trigger kupa_wine_stock_guard before insert on public.kupa_wine_stock_movements for each row execute function public.kupa_wine_check_movement();
create trigger kupa_wine_subsidy_guard before insert on public.kupa_wine_subsidies for each row execute function public.kupa_wine_check_movement();
revoke all on function public.kupa_wine_check_movement() from public,anon,authenticated;
grant execute on function public.kupa_wine_check_movement() to authenticated;
create function public.kupa_wine_pay_full(p_order uuid) returns numeric language plpgsql security invoker set search_path=public,pg_catalog as $$
declare b public.kupa_wine_order_balances%rowtype; sid uuid;
begin
 select sale_id into sid from public.kupa_wine_orders where id=p_order;
 if not found then raise exception 'Order not found'; end if;
 perform 1 from public.kupa_wine_sales where id=sid and status='open' for update;
 if not found then raise exception 'Sale must be open'; end if;
 select * into b from public.kupa_wine_order_balances where id=p_order;
 if b.debt<=0 then return 0; end if;
 insert into public.kupa_wine_cash_movements(sale_id,order_id,movement_type,amount) values(sid,p_order,case when b.is_personal then 'personal_purchase_in' else 'customer_in' end,b.debt);
 return b.debt;
end $$;
create function public.kupa_wine_deliver_full(p_order uuid,p_approve_unpaid boolean default false) returns integer language plpgsql security invoker set search_path=public,pg_catalog as $$
declare b public.kupa_wine_order_balances%rowtype; sid uuid; item record; n integer:=0;
begin
 select sale_id into sid from public.kupa_wine_orders where id=p_order;
 if not found then raise exception 'Order not found'; end if;
 perform 1 from public.kupa_wine_sales where id=sid and status='open' for update;
 if not found then raise exception 'Sale must be open'; end if;
 select * into b from public.kupa_wine_order_balances where id=p_order;
 if b.debt>0 and not p_approve_unpaid then raise exception 'Unpaid delivery requires approval'; end if;
 for item in select oi.*,oi.quantity-coalesce((select sum(case movement_type when 'delivered' then quantity else -quantity end) from public.kupa_wine_stock_movements where item_id=oi.id and movement_type in ('delivered','returned_customer')),0) remaining from public.kupa_wine_order_items oi where order_id=p_order loop
 if item.remaining>0 then
 insert into public.kupa_wine_stock_movements(sale_id,product_id,item_id,movement_type,quantity,unit,unpaid_approved) values(sid,item.product_id,item.id,'delivered',item.remaining,item.unit,p_approve_unpaid);
 n:=n+1;
 end if;
 end loop;
 return n;
end $$;
revoke all on function public.kupa_wine_pay_full(uuid),public.kupa_wine_deliver_full(uuid,boolean) from public,anon,authenticated;
grant execute on function public.kupa_wine_pay_full(uuid),public.kupa_wine_deliver_full(uuid,boolean) to authenticated;
