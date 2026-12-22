create function public.kupa_wine_open_sale(p_name text) returns uuid
language plpgsql security invoker set search_path=public,pg_catalog as $$
declare sid uuid;
begin
 insert into public.kupa_wine_sales(name) values(btrim(p_name)) returning id into sid;
 insert into public.kupa_wine_sale_prices(sale_id,product_id,customer_price,bottles_per_case,sale_unit,supplier_unit)
 select sid,id,case name when 'מיץ ענבים' then 160 when 'מיץ ענבים לבן' then 200 end,bottles_per_case,sale_unit,supplier_unit
 from public.kupa_wine_products where name in ('מיץ ענבים','מיץ ענבים לבן') and active;
 return sid;
end $$;
create function public.kupa_wine_import_orders(p_sale uuid,p_filename text,p_rows jsonb) returns jsonb
language plpgsql security invoker set search_path=public,pg_catalog as $$
declare r jsonb; it jsonb; iid uuid; cid uuid; oid uuid; pr public.kupa_wine_sale_prices%rowtype; xid text; added integer:=0; skipped integer:=0;
begin
 if jsonb_typeof(p_rows)<>'array' or jsonb_array_length(p_rows)>5000 then raise exception 'Invalid import rows'; end if;
 perform 1 from public.kupa_wine_sales where id=p_sale and status='open' for update;
 if not found then raise exception 'Sale must be open'; end if;
 insert into public.kupa_wine_imports(sale_id,file_name,metadata) values(p_sale,p_filename,jsonb_build_object('input_rows',jsonb_array_length(p_rows))) returning id into iid;
 for r in select value from jsonb_array_elements(p_rows) loop
 xid:=nullif(btrim(r->>'external_order_id'),'');
 if xid is null or nullif(btrim(r->>'first_name'),'') is null or jsonb_typeof(r->'items') is distinct from 'array' or jsonb_array_length(r->'items')=0 then raise exception 'Import row requires order id, name and mapped products'; end if;
 if exists(select 1 from public.kupa_wine_orders where sale_id=p_sale and external_order_id=xid) then skipped:=skipped+1; continue; end if;
 insert into public.kupa_wine_customers(first_name,last_name,street,house_no,apartment,phone,mobile,email,resident,full_time_student)
 values(btrim(r->>'first_name'),coalesce(r->>'last_name',''),r->>'street',r->>'house_no',r->>'apartment',r->>'phone',r->>'mobile',r->>'email',(r->>'resident')::boolean,(r->>'full_time_student')::boolean) returning id into cid;
 insert into public.kupa_wine_orders(sale_id,customer_id,external_order_id,external_created_at,external_transaction_id,original_total,original_data,import_id)
 values(p_sale,cid,xid,(r->>'external_created_at')::timestamptz,r->>'external_transaction_id',(r->>'original_total')::numeric,r->'source',iid) returning id into oid;
 for it in select value from jsonb_array_elements(r->'items') loop
 select * into pr from public.kupa_wine_sale_prices where sale_id=p_sale and product_id=(it->>'product_id')::uuid;
 if not found then raise exception 'Unknown product or missing sale price'; end if;
 insert into public.kupa_wine_order_items(order_id,sale_id,product_id,quantity,unit_price,unit) values(oid,p_sale,pr.product_id,(it->>'quantity')::numeric,pr.customer_price,pr.sale_unit);
 end loop;
 added:=added+1;
 end loop;
 return jsonb_build_object('added',added,'skipped',skipped,'import_id',iid);
end $$;
revoke all on function public.kupa_wine_open_sale(text),public.kupa_wine_import_orders(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.kupa_wine_open_sale(text),public.kupa_wine_import_orders(uuid,text,jsonb) to authenticated;

create view public.kupa_wine_supplier_report with (security_invoker=true) as
with demand as (
 select sp.sale_id,sp.product_id,p.name,sp.supplier_unit,sp.supplier_cost,sp.bottles_per_case,
 coalesce(sum(case when not o.is_personal then case when oi.unit=sp.supplier_unit then oi.quantity when oi.unit='bottle' and sp.supplier_unit='case' then oi.quantity/nullif(sp.bottles_per_case,0) when oi.unit='case' and sp.supplier_unit='bottle' then oi.quantity*sp.bottles_per_case end end),0) as customer_quantity,
 coalesce(sum(case when o.is_personal then case when oi.unit=sp.supplier_unit then oi.quantity when oi.unit='bottle' and sp.supplier_unit='case' then oi.quantity/nullif(sp.bottles_per_case,0) when oi.unit='case' and sp.supplier_unit='bottle' then oi.quantity*sp.bottles_per_case end end),0) as personal_quantity,
 count(oi.id) filter(where oi.unit<>sp.supplier_unit and (sp.bottles_per_case is null or oi.unit='unit' or sp.supplier_unit='unit')) as unresolved
 from public.kupa_wine_sale_prices sp join public.kupa_wine_products p on p.id=sp.product_id left join public.kupa_wine_order_items oi on oi.sale_id=sp.sale_id and oi.product_id=sp.product_id left join public.kupa_wine_orders o on o.id=oi.order_id
 group by sp.sale_id,sp.product_id,p.name,sp.supplier_unit,sp.supplier_cost,sp.bottles_per_case
)
select *,case when unresolved=0 then ceil(customer_quantity+personal_quantity) end as supplier_quantity,
 case when unresolved=0 and supplier_unit='case' then (ceil(customer_quantity+personal_quantity)-(customer_quantity+personal_quantity))*bottles_per_case end as excess_bottles,
 case when unresolved=0 then ceil(customer_quantity+personal_quantity)*supplier_cost end as supplier_total
from demand;
revoke all on public.kupa_wine_supplier_report from public,anon,authenticated;
grant select on public.kupa_wine_supplier_report to authenticated;
create view public.kupa_wine_stock_summary with (security_invoker=true) as
select sale_id,product_id,unit,
 coalesce(sum(quantity) filter (where movement_type='supplier_order'),0) ordered,
 coalesce(sum(quantity) filter (where movement_type='received'),0) received,
 coalesce(sum(case movement_type when 'returned_customer' then -quantity when 'delivered' then quantity else 0 end),0) delivered,
 coalesce(sum(quantity) filter (where movement_type='returned_supplier'),0) returned_supplier,
 sum(case movement_type when 'received' then quantity when 'returned_customer' then quantity when 'adjustment_in' then quantity when 'delivered' then -quantity when 'returned_supplier' then -quantity when 'adjustment_out' then -quantity else 0 end) physical_remaining
from public.kupa_wine_stock_movements group by sale_id,product_id,unit;
revoke all on public.kupa_wine_stock_summary from public,anon,authenticated;
grant select on public.kupa_wine_stock_summary to authenticated;
create view public.kupa_wine_settlement with (security_invoker=true) as
select s.id sale_id,s.name,
 coalesce((select sum(original_price) from public.kupa_wine_order_balances b where b.sale_id=s.id),0) orders_total,
 coalesce((select sum(debt) from public.kupa_wine_order_balances b where b.sale_id=s.id),0) customer_debt,
 coalesce((select sum(funding_debt) from public.kupa_wine_order_balances b where b.sale_id=s.id),0) funding_debt,
 (select case when count(*) filter(where supplier_total is null and customer_quantity+personal_quantity>0)>0 then null else coalesce(sum(supplier_total),0) end from public.kupa_wine_supplier_report sp where sp.sale_id=s.id) supplier_cost,
 coalesce((select sum(amount) from public.kupa_wine_cash_movements c where c.sale_id=s.id and movement_type='supplier_out'),0) supplier_paid,
 coalesce((select sum(case when movement_type in ('supplier_out','advance_return_out','customer_refund_out','correction_out') then -amount else amount end) from public.kupa_wine_cash_movements c where c.sale_id=s.id),0) cash_balance
from public.kupa_wine_sales s;
revoke all on public.kupa_wine_settlement from public,anon,authenticated;
grant select on public.kupa_wine_settlement to authenticated;
