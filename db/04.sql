create function public.kupa_wine_create_order(p_sale uuid,p_customer jsonb,p_items jsonb,p_personal boolean default false) returns uuid
language plpgsql security invoker set search_path=public,pg_catalog as $$
declare cid uuid; oid uuid; it jsonb; pr public.kupa_wine_sale_prices%rowtype;
begin
 perform 1 from public.kupa_wine_sales where id=p_sale and status='open' for update;
 if not found or jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items)=0 then raise exception 'Sale or items invalid'; end if;
 insert into public.kupa_wine_customers(first_name,last_name,phone,street,house_no) values(p_customer->>'first_name',coalesce(p_customer->>'last_name',''),p_customer->>'phone',p_customer->>'street',p_customer->>'house_no') returning id into cid;
 insert into public.kupa_wine_orders(sale_id,customer_id,is_personal) values(p_sale,cid,p_personal) returning id into oid;
 for it in select value from jsonb_array_elements(p_items) loop
 select * into pr from public.kupa_wine_sale_prices where sale_id=p_sale and product_id=(it->>'product_id')::uuid;
 if not found then raise exception 'Unknown product price'; end if;
 insert into public.kupa_wine_order_items(sale_id,order_id,product_id,quantity,unit,unit_price) values(p_sale,oid,pr.product_id,(it->>'quantity')::numeric,pr.sale_unit,pr.customer_price);
 end loop;
 return oid;
end $$;
alter table public.kupa_wine_sales add column closure_cash_count numeric(12,2) check(closure_cash_count>=0),add column closure_snapshot jsonb;
create function public.kupa_wine_close_sale(p_sale uuid,p_count numeric,p_ack boolean) returns jsonb
language plpgsql security invoker set search_path=public,pg_catalog as $$
declare snap jsonb; v public.kupa_wine_settlement%rowtype;
begin
 if p_ack is distinct from true or p_count is null or p_count<0 then raise exception 'Count cash and confirm exceptions'; end if;
 perform 1 from public.kupa_wine_sales where id=p_sale and status='open' for update;
 if not found then raise exception 'Sale not open'; end if;
 select * into v from public.kupa_wine_settlement where sale_id=p_sale;
 select jsonb_build_object('cash_count',p_count,'cash_balance',v.cash_balance,'cash_difference',p_count-v.cash_balance,'customer_debt',v.customer_debt,'funding_debt',v.funding_debt,'supplier_cost',v.supplier_cost,'supplier_paid',v.supplier_paid,'received_unpaid',(select count(*) from public.kupa_wine_order_balances where sale_id=p_sale and debt>0 and delivered_count>0),'paid_waiting',(select count(*) from public.kupa_wine_order_balances where sale_id=p_sale and debt=0 and delivered_count<item_count),'stock',coalesce((select jsonb_agg(to_jsonb(s)) from public.kupa_wine_stock_summary s where sale_id=p_sale),'[]'::jsonb)) into snap;
 update public.kupa_wine_sales set status='closed',closed_at=now(),closed_by=auth.uid(),closure_cash_count=p_count,closure_snapshot=snap where id=p_sale;
 return snap;
end $$;
create function public.kupa_wine_guard_order_edit() returns trigger language plpgsql security invoker set search_path=public,pg_catalog as $$
declare sid uuid; oid uuid;
begin
 sid:=new.sale_id;
 perform 1 from public.kupa_wine_sales where id=sid and status='open' for update;
 if not found then raise exception 'Sale must be open'; end if;
 if tg_table_name='kupa_wine_order_items' then
 oid:=new.order_id;
 if exists(select 1 from public.kupa_wine_cash_movements where order_id=oid) or exists(select 1 from public.kupa_wine_subsidies where order_id=oid) or exists(select 1 from public.kupa_wine_stock_movements m join public.kupa_wine_order_items i on i.id=m.item_id where i.order_id=oid) then raise exception 'Order with posted activity needs a controlled adjustment'; end if;
 end if;
 return new;
end $$;
create trigger kupa_wine_edit_order_guard before insert or update on public.kupa_wine_orders for each row execute function public.kupa_wine_guard_order_edit();
create trigger kupa_wine_edit_item_guard before insert or update on public.kupa_wine_order_items for each row execute function public.kupa_wine_guard_order_edit();
create trigger kupa_wine_price_guard before insert or update on public.kupa_wine_sale_prices for each row execute function public.kupa_wine_guard_order_edit();
revoke all on function public.kupa_wine_create_order(uuid,jsonb,jsonb,boolean),public.kupa_wine_close_sale(uuid,numeric,boolean),public.kupa_wine_guard_order_edit() from public,anon,authenticated;
grant execute on function public.kupa_wine_create_order(uuid,jsonb,jsonb,boolean),public.kupa_wine_close_sale(uuid,numeric,boolean),public.kupa_wine_guard_order_edit() to authenticated;
