b_publishable_Y_IYDGob1HgRHRCNhdtFqQ_b3-A6sbR- KALKI GAMING CAFE: secure Supabase setup
-- Run in Supabase SQL Editor AFTER the initial tables have been created.
-- Safe to re-run for the policies/functions below.
create extension if not exists btree_gist;

-- Ensure each customer has a wallet row.
create or replace function public.ensure_wallet()
returns trigger language plpgsql security definer set search_path = public
as $$ begin
  insert into public.wallets(user_id, coins) values(new.id,0)
  on conflict(user_id) do nothing;
  return new;
end $$;
drop trigger if exists create_wallet_for_new_user on auth.users;
create trigger create_wallet_for_new_user after insert on auth.users
for each row execute function public.ensure_wallet();

-- Owner accounts are explicitly allow-listed here by the project owner.
create table if not exists public.admin_users(
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

-- Prevent overlapping active reservations for the same resource and date.
do $$ begin
  if not exists (select 1 from pg_constraint where conname='bookings_no_overlap') then
    alter table public.bookings add constraint bookings_no_overlap
    exclude using gist (
      resource_id with =,
      booking_date with =,
      tsrange(booking_date + start_time, booking_date + end_time, '[)') with &&
    ) where (status <> 'cancelled');
  end if;
end $$;

alter table public.resources enable row level security;
alter table public.bookings enable row level security;
alter table public.wallets enable row level security;
alter table public.coin_transactions enable row level security;
alter table public.redeem_codes enable row level security;
alter table public.admin_users enable row level security;

drop policy if exists "resources visible to everyone" on public.resources;
create policy "resources visible to everyone" on public.resources for select using (true);
drop policy if exists "customers read own bookings" on public.bookings;
create policy "customers read own bookings" on public.bookings for select to authenticated using (customer_id = auth.uid() or exists(select 1 from public.admin_users a where a.user_id=auth.uid()));
drop policy if exists "admins update bookings" on public.bookings;
create policy "admins update bookings" on public.bookings for update to authenticated using (exists(select 1 from public.admin_users a where a.user_id=auth.uid())) with check (exists(select 1 from public.admin_users a where a.user_id=auth.uid()));
drop policy if exists "users read own wallet" on public.wallets;
create policy "users read own wallet" on public.wallets for select to authenticated using (user_id=auth.uid() or exists(select 1 from public.admin_users a where a.user_id=auth.uid()));
drop policy if exists "users read own transactions" on public.coin_transactions;
create policy "users read own transactions" on public.coin_transactions for select to authenticated using (user_id=auth.uid() or exists(select 1 from public.admin_users a where a.user_id=auth.uid()));
drop policy if exists "users read own codes" on public.redeem_codes;
create policy "users read own codes" on public.redeem_codes for select to authenticated using (user_id=auth.uid() or exists(select 1 from public.admin_users a where a.user_id=auth.uid()));
drop policy if exists "admins read admin list" on public.admin_users;
create policy "admins read admin list" on public.admin_users for select to authenticated using (user_id=auth.uid());

-- Clients cannot directly create or alter bookings, wallet balances, transactions or codes.
revoke insert, update, delete on public.bookings from anon, authenticated;
revoke insert, update, delete on public.wallets from anon, authenticated;
revoke insert, update, delete on public.coin_transactions from anon, authenticated;
revoke insert, update, delete on public.redeem_codes from anon, authenticated;
revoke insert, update, delete on public.admin_users from anon, authenticated;

create or replace function public.create_booking(
  p_resource_id bigint, p_customer_name text, p_booking_date date,
  p_start_time time, p_end_time time
) returns uuid language plpgsql security definer set search_path=public
as $$
declare new_id uuid;
begin
  if auth.uid() is null then raise exception 'Please sign in first'; end if;
  if length(trim(coalesce(p_customer_name,''))) < 2 then raise exception 'Enter your name'; end if;
  if p_booking_date < current_date then raise exception 'Choose today or a future date'; end if;
  if p_end_time <= p_start_time then raise exception 'End time must be after start time'; end if;
  if not exists(select 1 from public.resources where id=p_resource_id and is_active=true) then raise exception 'This station is unavailable'; end if;
  insert into public.bookings(customer_id,resource_id,customer_name,booking_date,start_time,end_time,status)
  values(auth.uid(),p_resource_id,trim(p_customer_name),p_booking_date,p_start_time,p_end_time,'pending')
  returning id into new_id;
  return new_id;
exception when exclusion_violation then
  raise exception 'That station is already booked for part of this time. Choose another time.';
end $$;
grant execute on function public.create_booking(bigint,text,date,time,time) to authenticated;

-- Only an allow-listed cafe admin can confirm/complete/cancel and award coins.
create or replace function public.admin_set_booking_status(
  p_booking_id uuid, p_status text, p_coins integer default 0
) returns void language plpgsql security definer set search_path=public
as $$
declare b public.bookings%rowtype;
begin
  if not exists(select 1 from public.admin_users where user_id=auth.uid()) then raise exception 'Admin access required'; end if;
  if p_status not in ('confirmed','completed','cancelled') then raise exception 'Invalid status'; end if;
  if p_coins < 0 or p_coins > 10000 then raise exception 'Invalid coin amount'; end if;
  select * into b from public.bookings where id=p_booking_id for update;
  if not found then raise exception 'Booking not found'; end if;
  update public.bookings set status=p_status where id=p_booking_id;
  if p_status='completed' and b.status <> 'completed' and p_coins > 0 then
    insert into public.wallets(user_id,coins) values(b.customer_id,p_coins)
    on conflict(user_id) do update set coins=public.wallets.coins+p_coins;
    insert into public.coin_transactions(user_id,coins,description)
    values(b.customer_id,p_coins,'Reward for completed booking '||p_booking_id::text);
  end if;
end $$;
grant execute on function public.admin_set_booking_status(uuid,text,integer) to authenticated;

-- Admin-only: issue a Kalki voucher by converting coins. This is NOT an Amazon/Flipkart code.
create or replace function public.convert_coins_to_voucher(
  p_coins integer, p_discount_amount numeric
) returns text language plpgsql security definer set search_path=public
as $$
declare new_code text; balance integer;
begin
  if auth.uid() is null then raise exception 'Please sign in'; end if;
  if p_coins < 1 or p_discount_amount <= 0 or p_discount_amount > 5000 then raise exception 'Invalid voucher request'; end if;
  select coins into balance from public.wallets where user_id=auth.uid() for update;
  if coalesce(balance,0) < p_coins then raise exception 'Not enough coins'; end if;
  update public.wallets set coins=coins-p_coins where user_id=auth.uid();
  insert into public.coin_transactions(user_id,coins,description)
  values(auth.uid(),-p_coins,'Converted coins into Kalki voucher');
  new_code := 'KALKI-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,10));
  insert into public.redeem_codes(user_id,code,discount_amount,coins_used,status,expires_at)
  values(auth.uid(),new_code,p_discount_amount,p_coins,'unused',now()+interval '90 days');
  return new_code;
end $$;
grant execute on function public.convert_coins_to_voucher(integer,numeric) to authenticated;

-- IMPORTANT OWNER SETUP:
-- 1. Create your own customer account through the website.
-- 2. Copy that account's UUID from Authentication > Users.
-- 3. Replace YOUR-USER-UUID below and run this one statement to grant owner access:
-- insert into public.admin_users(user_id) values ('YOUR-USER-UUID') on conflict do nothing;
--
-- Keep the Supabase service_role key private. Never put it in website code.
