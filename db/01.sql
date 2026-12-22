create table public.kupa_wine_admins (
 user_id uuid primary key references auth.users(id), granted_at timestamptz not null default now()
);
-- Provision a verified administrator separately using a trusted server-side migration.
alter table public.kupa_wine_admins enable row level security;
revoke all on public.kupa_wine_admins from public, anon, authenticated;
grant select on public.kupa_wine_admins to authenticated;
create policy kupa_wine_admin_self on public.kupa_wine_admins for select to authenticated using (user_id=(select auth.uid()));
create table public.kupa_wine_sales (
 id uuid primary key default gen_random_uuid(), name text not null unique check(btrim(name)<>''), status text not null default 'open' check(status in ('open','closed')), created_at timestamptz not null default now(), closed_at timestamptz, closed_by uuid references auth.users(id)
);
create table public.kupa_wine_customers (
 id uuid primary key default gen_random_uuid(), first_name text not null, last_name text not null default '', street text, house_no text, apartment text, phone text, mobile text, email text, resident boolean, full_time_student boolean, created_at timestamptz not null default now()
);
create table public.kupa_wine_products (
 id uuid primary key default gen_random_uuid(), name text not null unique, active boolean not null default true, sale_unit text not null check(sale_unit in ('case','bottle','unit')), supplier_unit text not null check(supplier_unit in ('case','bottle','unit')), bottles_per_case integer check(bottles_per_case>0)
);
create table public.kupa_wine_sale_prices (
 sale_id uuid not null references public.kupa_wine_sales(id), product_id uuid not null references public.kupa_wine_products(id), customer_price numeric(12,2) not null check(customer_price>=0), supplier_cost numeric(12,2) check(supplier_cost>=0), bottles_per_case integer check(bottles_per_case>0), sale_unit text not null check(sale_unit in ('case','bottle','unit')), supplier_unit text not null check(supplier_unit in ('case','bottle','unit')), primary key(sale_id,product_id)
);
create table public.kupa_wine_imports (
 id uuid primary key default gen_random_uuid(), sale_id uuid not null references public.kupa_wine_sales(id), file_name text not null, created_at timestamptz not null default now(), created_by uuid not null default auth.uid() references auth.users(id), metadata jsonb not null default '{}'::jsonb, unique(id,sale_id)
);
create table public.kupa_wine_orders (
 id uuid primary key default gen_random_uuid(), sale_id uuid not null references public.kupa_wine_sales(id), customer_id uuid not null references public.kupa_wine_customers(id), external_order_id text, external_created_at timestamptz, external_transaction_id text, original_total numeric(12,2) check(original_total>=0), original_data jsonb, import_id uuid, is_personal boolean not null default false, notes text not null default '', created_at timestamptz not null default now(), unique(sale_id,external_order_id), unique(id,sale_id), foreign key(import_id,sale_id) references public.kupa_wine_imports(id,sale_id)
);
create table public.kupa_wine_order_items (
 id uuid primary key default gen_random_uuid(), order_id uuid not null, sale_id uuid not null, product_id uuid not null, quantity numeric(12,4) not null check(quantity>0), unit_price numeric(12,2) not null check(unit_price>=0), unit text not null check(unit in ('case','bottle','unit')), notes text not null default '', foreign key(order_id,sale_id) references public.kupa_wine_orders(id,sale_id), foreign key(sale_id,product_id) references public.kupa_wine_sale_prices(sale_id,product_id), unique(id,sale_id,product_id)
);
create table public.kupa_wine_subsidies (
 id uuid primary key default gen_random_uuid(), order_id uuid not null, sale_id uuid not null, category text not null check(category in ('yellow','green','orange')), funder_name text not null check(btrim(funder_name)<>''), amount numeric(12,2) not null check(amount>0), notes text not null default '', created_by uuid not null default auth.uid() references auth.users(id), created_at timestamptz not null default now(), foreign key(order_id,sale_id) references public.kupa_wine_orders(id,sale_id), unique(id,sale_id)
);
create table public.kupa_wine_cash_movements (
 id uuid primary key default gen_random_uuid(), sale_id uuid not null references public.kupa_wine_sales(id), order_id uuid, subsidy_id uuid, movement_type text not null check(movement_type in ('advance_in','customer_in','donor_in','personal_purchase_in','personal_subsidy_in','supplier_out','advance_return_out','supplier_refund_in','kupa_subsidy_in','customer_refund_out','correction_in','correction_out')), amount numeric(12,2) not null check(amount>0), notes text not null default '', created_by uuid not null default auth.uid() references auth.users(id), created_at timestamptz not null default now(), idempotency_key uuid not null default gen_random_uuid() unique, foreign key(order_id,sale_id) references public.kupa_wine_orders(id,sale_id), foreign key(subsidy_id,sale_id) references public.kupa_wine_subsidies(id,sale_id), check((movement_type not in ('customer_in','personal_purchase_in','customer_refund_out') or order_id is not null) and (movement_type not in ('donor_in','personal_subsidy_in','kupa_subsidy_in') or subsidy_id is not null))
);
create table public.kupa_wine_stock_movements (
 id uuid primary key default gen_random_uuid(), sale_id uuid not null, product_id uuid not null, item_id uuid, movement_type text not null check(movement_type in ('supplier_order','received','delivered','returned_supplier','returned_customer','adjustment_in','adjustment_out')), quantity numeric(12,4) not null check(quantity>0), unit text not null check(unit in ('case','bottle','unit')), unpaid_approved boolean not null default false, notes text not null default '', created_by uuid not null default auth.uid() references auth.users(id), created_at timestamptz not null default now(), idempotency_key uuid not null default gen_random_uuid() unique, foreign key(sale_id,product_id) references public.kupa_wine_sale_prices(sale_id,product_id), foreign key(item_id,sale_id,product_id) references public.kupa_wine_order_items(id,sale_id,product_id), check(movement_type not in ('delivered','returned_customer') or item_id is not null)
);
create index kupa_wine_orders_sale_idx on public.kupa_wine_orders(sale_id);
create index kupa_wine_order_items_order_idx on public.kupa_wine_order_items(order_id);
create index kupa_wine_subsidies_order_idx on public.kupa_wine_subsidies(order_id);
create index kupa_wine_cash_sale_order_idx on public.kupa_wine_cash_movements(sale_id,order_id);
create index kupa_wine_cash_subsidy_idx on public.kupa_wine_cash_movements(subsidy_id);
create index kupa_wine_stock_sale_item_idx on public.kupa_wine_stock_movements(sale_id,item_id);
do $$
declare t text;
begin
 foreach t in array array['sales','customers','products','sale_prices','imports','orders','order_items','subsidies','cash_movements','stock_movements'] loop
 execute format('alter table public.%I enable row level security','kupa_wine_'||t);
 execute format('revoke all on public.%I from public,anon,authenticated','kupa_wine_'||t);
 execute format('grant select on public.%I to authenticated','kupa_wine_'||t);
 execute format('create policy kupa_wine_read on public.%I for select to authenticated using (exists(select 1 from public.kupa_wine_admins where user_id=(select auth.uid())))','kupa_wine_'||t);
 if t not in ('cash_movements','stock_movements','imports','subsidies') then
 execute format('grant insert,update on public.%I to authenticated','kupa_wine_'||t);
 execute format('create policy kupa_wine_insert on public.%I for insert to authenticated with check (exists(select 1 from public.kupa_wine_admins where user_id=(select auth.uid())))','kupa_wine_'||t);
 execute format('create policy kupa_wine_edit on public.%I for update to authenticated using (exists(select 1 from public.kupa_wine_admins where user_id=(select auth.uid()))) with check(exists(select 1 from public.kupa_wine_admins where user_id=(select auth.uid())))','kupa_wine_'||t);
 else
 execute format('grant insert on public.%I to authenticated','kupa_wine_'||t);
 execute format('create policy kupa_wine_insert on public.%I for insert to authenticated with check (created_by=(select auth.uid()) and exists(select 1 from public.kupa_wine_admins where user_id=(select auth.uid())))','kupa_wine_'||t);
 end if;
 end loop;
end $$;
insert into public.kupa_wine_products(name,sale_unit,supplier_unit) values ('מיץ ענבים','case','case'),('מיץ ענבים לבן','case','case');
