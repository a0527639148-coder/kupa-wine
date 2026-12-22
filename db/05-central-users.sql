alter table public.kupa_activation add column if not exists user_code text;
alter table public.kupa_activation add column if not exists wine_access boolean not null default false;
insert into public.kupa_activation(username,user_code) values ('אורח','1628') on conflict(username) do nothing;
update public.kupa_activation a set user_code=v.code,wine_access=true from (values ('יעקב','1712'),('שמעון','34765'),('אסתר','1642'),('פרוש','8263'),('דוד','464')) v(name,code) where a.username=v.name;
create schema if not exists kupa_internal;
revoke all on schema kupa_internal from public,anon,authenticated;
create or replace function kupa_internal.sync_wine_staff() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.wine_access and new.activated_at is not null then
  insert into public.kupa_wine_admins(user_id) select u.id from auth.users u where u.email=new.login_id::text||'@kupa.invalid' and u.deleted_at is null and u.email_confirmed_at is not null on conflict do nothing;
 elsif not new.wine_access then
  delete from public.kupa_wine_admins w using auth.users u where w.user_id=u.id and u.email=new.login_id::text||'@kupa.invalid';
 end if;
 return new;
end $$;
revoke all on function kupa_internal.sync_wine_staff() from public,anon,authenticated;
create trigger kupa_sync_wine_staff after insert or update of activated_at,wine_access on public.kupa_activation for each row execute function kupa_internal.sync_wine_staff();
update public.kupa_activation set wine_access=wine_access where wine_access;
