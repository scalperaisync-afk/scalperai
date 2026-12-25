-- Scalpin EA: Supabase setup v7. Safe to re-run. Paste into Supabase > SQL Editor > Run.

create table if not exists accounts(
 id text primary key default gen_random_uuid()::text,
 name text not null, no text not null, server text not null,
 broker text not null default 'Other', platform text not null default 'MetaTrader 5',
 code text not null,
 status text not null default 'active' check (status in ('active','suspended')),
 run boolean not null default false,
 settings jsonb not null default '{"lot":0.2,"ref":1000,"max":3,"ops":3,"tp":60,"cd":0,"grp":true,"ins":["XAUUSD"]}',
 deposit numeric not null default 0, balance numeric not null default 0, equity numeric not null default 0,
 closed int not null default 0, wins int not null default 0,
 cmd text, last_seen timestamptz, created_at timestamptz not null default now(),
 unique(no,server));
alter table accounts add column if not exists demo_mode boolean not null default false;
alter table accounts add column if not exists simulation_mode boolean not null default false;
alter table accounts add column if not exists admin_display_balance numeric;
alter table accounts add column if not exists admin_display_win_rate numeric;
alter table accounts add column if not exists simulation_win_probability numeric not null default 65;
do $$ begin
 if not exists(select 1 from pg_constraint where conname='accounts_admin_display_balance_nonnegative') then
  alter table accounts add constraint accounts_admin_display_balance_nonnegative check(admin_display_balance is null or admin_display_balance>=0);
 end if;
 if not exists(select 1 from pg_constraint where conname='accounts_admin_display_win_rate_range') then
  alter table accounts add constraint accounts_admin_display_win_rate_range check(admin_display_win_rate is null or admin_display_win_rate between 0 and 100);
 end if;
 if not exists(select 1 from pg_constraint where conname='accounts_simulation_win_probability_range') then
  alter table accounts add constraint accounts_simulation_win_probability_range check(simulation_win_probability between 0 and 100);
 end if;
end $$;
create table if not exists positions(id bigint generated always as identity primary key, account_id text not null references accounts(id) on delete cascade,
 ticket text, sym text, side text, lots numeric, open_price numeric, mark numeric, profit numeric, opened_at timestamptz default now());
create table if not exists trades(id bigint generated always as identity primary key, account_id text not null references accounts(id) on delete cascade,
 ticket text, sym text, side text, lots numeric, profit numeric, closed_at timestamptz default now(), unique(account_id,ticket));
create table if not exists demo_state(
 account_id text primary key references accounts(id) on delete cascade,
 run boolean not null default false, deposit numeric not null default 1000,
 balance numeric not null default 1000, equity numeric not null default 1000,
 simulation_writer text, simulation_writer_until timestamptz,
 updated_at timestamptz not null default now());
alter table demo_state add column if not exists simulation_writer text;
alter table demo_state add column if not exists simulation_writer_until timestamptz;
create table if not exists demo_positions(
 id bigint generated always as identity primary key, account_id text not null references accounts(id) on delete cascade,
 ticket text not null, sym text not null, side text not null check (side in ('BUY','SELL')),
 lots numeric not null check (lots>0), open_price numeric not null, mark numeric not null,
 profit numeric not null, life_ms integer not null default 10000 check(life_ms>0),
 opened_at timestamptz not null default now(), unique(account_id,ticket));
alter table demo_positions add column if not exists simulation_win boolean;
create table if not exists demo_trades(
 id bigint generated always as identity primary key, account_id text not null references accounts(id) on delete cascade,
 ticket text not null, sym text not null, side text not null check (side in ('BUY','SELL')),
 lots numeric not null check (lots>0), profit numeric not null,
 closed_at timestamptz not null default now(), unique(account_id,ticket));
create table if not exists admins(user_id uuid primary key references auth.users(id) on delete cascade);
create table if not exists app_config(
 id text primary key default 'public' check(id='public'),
 broker_options jsonb not null default '["Other","PUPrime","Exness","IC Markets","XM","FBS","HFM","Pepperstone"]'::jsonb,
 platform_options jsonb not null default '["MetaTrader 5","MetaTrader 4","cTrader"]'::jsonb,
 payment_config jsonb not null default '{
  "price":150,
  "telegram":"scopeglobal",
  "whatsapp":"447403658299",
  "crypto_enabled":["BTC:Bitcoin","USDT:TRON"],
  "addresses":{"BTC:Bitcoin":"bc1qcutdx4r2ggx4swd0gfgytm6e5nzcy9a3ycafm7","ETH:Ethereum":"","USDT:TRON":"TKZjExYcEZ9135LMrrFrq3st9KZYE2j2f2","USDT:BNB Chain":"","USDT:Solana":"","USDT:Arbitrum":"","USDC:Solana":"","USDC:Base":"","USDC:BNB Chain":"","USDC:Arbitrum":""},
  "methods":[
   {"id":"remitly","name":"Remitly","instructions":"","enabled":true},
   {"id":"revolut","name":"Revolut","instructions":"","enabled":true},
   {"id":"taptap-send","name":"Taptap Send","instructions":"","enabled":true},
   {"id":"skrill","name":"Skrill","instructions":"","enabled":true},
   {"id":"western-union","name":"Western Union","instructions":"","enabled":true}
  ]
 }'::jsonb,
 updated_at timestamptz not null default now());
insert into app_config(id) values('public') on conflict(id) do nothing;
create table if not exists client_sessions(token uuid primary key default gen_random_uuid(), account_id text not null references accounts(id) on delete cascade, created_at timestamptz default now());
alter table client_sessions add column if not exists expires_at timestamptz not null default now()+interval '30 days';
create table if not exists login_fails(key text primary key, n int not null default 0, first_at timestamptz not null default now());
create table if not exists simulation_market_quotes(
 cache_key text primary key check(cache_key in ('forex','crypto')),
 prices jsonb,
 updated_at timestamptz,
 refresh_after timestamptz not null default 'epoch'::timestamptz,
 refresh_lock_id uuid,
 refresh_lock_until timestamptz);
alter table simulation_market_quotes drop constraint if exists simulation_market_quotes_cache_key_check;
alter table simulation_market_quotes add constraint simulation_market_quotes_cache_key_check check(cache_key in ('forex','crypto'));
insert into simulation_market_quotes(cache_key) values('forex'),('crypto') on conflict(cache_key) do nothing;
update simulation_market_quotes set refresh_after=now()+interval '15 minutes'
 where cache_key='forex' and prices is not null and refresh_after>now()+interval '15 minutes';
create index if not exists positions_acct on positions(account_id);
create index if not exists trades_acct_time on trades(account_id, closed_at desc);
create index if not exists demo_positions_acct on demo_positions(account_id);
create index if not exists demo_trades_acct_time on demo_trades(account_id, closed_at desc);

alter table accounts enable row level security; alter table positions enable row level security; alter table trades enable row level security;
alter table demo_state enable row level security; alter table demo_positions enable row level security; alter table demo_trades enable row level security;
alter table admins enable row level security; alter table app_config enable row level security;
alter table client_sessions enable row level security; alter table login_fails enable row level security;
alter table simulation_market_quotes enable row level security;
revoke all on simulation_market_quotes from public,anon,authenticated;
grant select,insert,update,delete on simulation_market_quotes to service_role;

create or replace function is_admin() returns boolean language sql security definer stable set search_path=public as $$ select exists(select 1 from admins where user_id=auth.uid()) $$;
drop policy if exists adm_accounts on accounts;  create policy adm_accounts  on accounts  for all to authenticated using(is_admin()) with check(is_admin());
drop policy if exists adm_positions on positions; create policy adm_positions on positions for all to authenticated using(is_admin()) with check(is_admin());
drop policy if exists adm_trades on trades;       create policy adm_trades    on trades    for all to authenticated using(is_admin()) with check(is_admin());
drop policy if exists adm_demo_state on demo_state; create policy adm_demo_state on demo_state for all to authenticated using(is_admin()) with check(is_admin());
drop policy if exists adm_demo_positions on demo_positions; create policy adm_demo_positions on demo_positions for all to authenticated using(is_admin()) with check(is_admin());
drop policy if exists adm_demo_trades on demo_trades; create policy adm_demo_trades on demo_trades for all to authenticated using(is_admin()) with check(is_admin());
drop policy if exists own_admin on admins;        create policy own_admin     on admins    for select to authenticated using(user_id=auth.uid());
drop policy if exists public_app_config_read on app_config; create policy public_app_config_read on app_config for select to anon,authenticated using(id='public');
drop policy if exists admin_app_config_update on app_config; create policy admin_app_config_update on app_config for update to authenticated using(is_admin()) with check(is_admin());

-- internal: session token -> account (expired sessions do not match)
create or replace function _acct(p_token uuid) returns accounts language sql security definer stable set search_path=public as $$
 select a.* from accounts a join client_sessions s on s.account_id=a.id where s.token=p_token and s.expires_at>now() $$;

-- internal: check account no + server + code, with lockout (10 bad tries per 15 min per account). Returns an empty row when invalid or locked.
create or replace function _auth(p_no text,p_server text,p_code text) returns accounts language plpgsql security definer set search_path=public as $$
declare a accounts; f login_fails; k text:=lower(trim(coalesce(p_no,'')))||'|'||lower(trim(coalesce(p_server,'')));
begin
 select * into f from login_fails where key=k;
 if f.key is not null and f.n>=10 and f.first_at>now()-interval '15 minutes' then return null; end if;
 select * into a from accounts where no=trim(p_no) and lower(server)=lower(trim(p_server)) and upper(code)=upper(trim(p_code));
 if a.id is not null then
  if f.key is not null then delete from login_fails where key=k; end if;
  return a;
 end if;
 insert into login_fails(key,n) values(k,1) on conflict (key) do update set
  n=case when login_fails.first_at<now()-interval '15 minutes' then 1 else login_fails.n+1 end,
  first_at=case when login_fails.first_at<now()-interval '15 minutes' then now() else login_fails.first_at end;
 return null;
end $$;
revoke execute on function _acct(uuid) from public, anon, authenticated;
revoke execute on function _auth(text,text,text) from public, anon, authenticated;

-- client app
create or replace function client_login(p_no text,p_server text,p_code text) returns jsonb language plpgsql security definer set search_path=public as $$
declare a accounts; t uuid;
begin
 a:=_auth(p_no,p_server,p_code);
 if a.id is null then return jsonb_build_object('ok',false,'error','Invalid account details or access code.'); end if;
 if a.status<>'active' then return jsonb_build_object('ok',false,'error','This account is suspended. Contact your administrator.'); end if;
 delete from client_sessions where expires_at<now();
 insert into client_sessions(account_id) values(a.id) returning token into t;
 return jsonb_build_object('ok',true,'token',t,'name',a.name,'no',a.no,'server',a.server,'broker',a.broker,'platform',a.platform);
end $$;

create or replace function admin_rotate_access_code(p_account_id text,p_code text) returns jsonb language plpgsql security definer set search_path=public as $$
begin
 if not is_admin() then return jsonb_build_object('ok',false,'error','Not allowed.'); end if;
 if upper(coalesce(p_code,'')) !~ '^SBA-([A-Z0-9]{5}-){5}[A-Z0-9]$' then
  return jsonb_build_object('ok',false,'error','Access code must match SBA-XXXXX-XXXXX-XXXXX-XXXXX-XXXXX-X.'); end if;
 update accounts set code=upper(p_code) where id=p_account_id;
 if not found then return jsonb_build_object('ok',false,'error','Account not found.'); end if;
 delete from client_sessions where account_id=p_account_id;
 return jsonb_build_object('ok',true);
end $$;

create or replace function client_state(p_token uuid) returns jsonb language plpgsql security definer set search_path=public as $$
declare a accounts; d demo_state;
begin
 select * into a from _acct(p_token);
 if a.id is null then return jsonb_build_object('ok',false,'error','session'); end if;
 if a.demo_mode or a.simulation_mode then
  select * into d from demo_state where account_id=a.id;
  if d.account_id is null then
   d.run:=false; d.deposit:=coalesce((a.settings->>'ref')::numeric,1000);
   d.balance:=d.deposit; d.equity:=d.deposit;
  end if;
  return jsonb_build_object('ok',true,'status',a.status,'demo_mode',a.demo_mode,'simulation_mode',a.simulation_mode,'simulation_win_probability',a.simulation_win_probability,'demo_updated_at',d.updated_at,'run',d.run,'settings',a.settings,'deposit',d.deposit,'balance',d.balance,'equity',d.equity,
   'admin_display_balance',a.admin_display_balance,'admin_display_win_rate',a.admin_display_win_rate,'account_name',a.name,'account_no',a.no,'server',a.server,'broker',a.broker,'platform',a.platform,
   'closed',(select count(*) from demo_trades where account_id=a.id),'wins',(select count(*) from demo_trades where account_id=a.id and profit>0),
   'positions',coalesce((select jsonb_agg(jsonb_build_object('ticket',ticket,'sym',sym,'side',side,'lots',lots,'open',open_price,'mark',mark,'profit',profit,'life',life_ms,'simulation_win',simulation_win,'t',opened_at) order by opened_at desc) from demo_positions where account_id=a.id),'[]'::jsonb),
   'trades',coalesce((select jsonb_agg(x) from (select jsonb_build_object('ticket',ticket,'sym',sym,'side',side,'lots',lots,'pl',profit,'t',closed_at) x from demo_trades where account_id=a.id order by closed_at desc limit 60) q),'[]'::jsonb));
 end if;
 return jsonb_build_object('ok',true,'status',a.status,'run',a.run,'settings',a.settings,'deposit',a.deposit,'balance',a.balance,'equity',a.equity,'closed',a.closed,'wins',a.wins,'simulation_win_probability',a.simulation_win_probability,
  'admin_display_balance',a.admin_display_balance,'admin_display_win_rate',a.admin_display_win_rate,'account_name',a.name,'account_no',a.no,'server',a.server,'broker',a.broker,'platform',a.platform,
  'demo_mode',false,'simulation_mode',false,
  'positions',coalesce((select jsonb_agg(jsonb_build_object('sym',sym,'side',side,'lots',lots,'open',open_price,'mark',mark,'profit',profit,'t',opened_at) order by opened_at desc) from positions where account_id=a.id),'[]'::jsonb),
  'trades',coalesce((select jsonb_agg(x) from (select jsonb_build_object('sym',sym,'side',side,'lots',lots,'pl',profit,'t',closed_at) x from trades where account_id=a.id order by closed_at desc limit 60) q),'[]'::jsonb));
end $$;

drop function if exists simulation_market_quotes_cache(text,jsonb,uuid);
create or replace function simulation_market_quotes_cache(p_cache_key text,p_action text,p_prices jsonb default null,p_lock_id uuid default null)
returns jsonb language plpgsql security definer set search_path=public as $$
declare c simulation_market_quotes; v_lock_id uuid; v_sym text; v_price numeric; v_symbols text[];
begin
 if coalesce(auth.role(),'')<>'service_role' then return jsonb_build_object('ok',false,'error','Not allowed.'); end if;
 if coalesce(p_cache_key,'') not in ('forex','crypto') then return jsonb_build_object('ok',false,'error','Unknown market quote cache.'); end if;
 if p_action='claim' then
  insert into simulation_market_quotes(cache_key) values(p_cache_key) on conflict(cache_key) do nothing;
  select * into c from simulation_market_quotes where cache_key=p_cache_key for update;
  if c.refresh_after>now() then
   if c.prices is not null then
    return jsonb_build_object('ok',true,'state','cached','prices',c.prices,'updated_at',c.updated_at,'refresh_after',c.refresh_after);
   end if;
   return jsonb_build_object('ok',true,'state','cooldown','retry_after',c.refresh_after);
  end if;
  if c.refresh_lock_until is not null and c.refresh_lock_until>now() then
   return jsonb_build_object('ok',true,'state','refreshing','prices',c.prices,'updated_at',c.updated_at,'retry_after',c.refresh_lock_until);
  end if;
  v_lock_id:=gen_random_uuid();
  update simulation_market_quotes set refresh_lock_id=v_lock_id,refresh_lock_until=now()+interval '2 minutes'
   where cache_key=p_cache_key returning * into c;
  return jsonb_build_object('ok',true,'state','claimed','lock_id',v_lock_id,'prices',c.prices,'updated_at',c.updated_at);
 elsif p_action='publish' then
  if p_cache_key='forex' then
   v_symbols:=array['EURUSD','GBPUSD','USDJPY','USDCHF','USDCAD','AUDUSD','NZDUSD','EURJPY','GBPJPY','EURGBP'];
   if p_prices ? 'XAGUSD' then v_symbols:=array_append(v_symbols,'XAGUSD'); end if;
  else
   v_symbols:=array['XAUUSD','BTCUSD','ETHUSD'];
  end if;
  if p_lock_id is null or p_prices is null or jsonb_typeof(p_prices)<>'object'
   or not (p_prices ?& v_symbols) then
   return jsonb_build_object('ok',false,'error','Invalid quote snapshot.'); end if;
  begin
   foreach v_sym in array v_symbols loop
    if jsonb_typeof(p_prices->v_sym)<>'number' then return jsonb_build_object('ok',false,'error','Invalid quote snapshot.'); end if;
    v_price:=(p_prices->>v_sym)::numeric;
    if v_price is null or v_price<=0 or v_price::text='NaN' then return jsonb_build_object('ok',false,'error','Invalid quote snapshot.'); end if;
   end loop;
  exception when others then
   return jsonb_build_object('ok',false,'error','Invalid quote snapshot.');
  end;
  update simulation_market_quotes set prices=p_prices,updated_at=now(),
   refresh_after=now()+case p_cache_key when 'forex' then interval '15 minutes' else interval '20 seconds' end,
   refresh_lock_id=null,refresh_lock_until=null
   where cache_key=p_cache_key and refresh_lock_id=p_lock_id and refresh_lock_until>now() returning * into c;
  if not found then return jsonb_build_object('ok',false,'error','Market quote refresh lease expired.'); end if;
  return jsonb_build_object('ok',true,'state','published','prices',c.prices,'updated_at',c.updated_at,'refresh_after',c.refresh_after);
 elsif p_action='fail' then
  if p_lock_id is null then return jsonb_build_object('ok',false,'error','Market quote refresh lease is required.'); end if;
  update simulation_market_quotes set refresh_after=now()+case p_cache_key when 'forex' then interval '1 hour' else interval '1 minute' end,
   refresh_lock_id=null,refresh_lock_until=null
   where cache_key=p_cache_key and refresh_lock_id=p_lock_id and refresh_lock_until>now() returning * into c;
  if not found then return jsonb_build_object('ok',false,'error','Market quote refresh lease expired.'); end if;
  return jsonb_build_object('ok',true,'state','failed','prices',c.prices,'updated_at',c.updated_at,'refresh_after',c.refresh_after);
 end if;
 return jsonb_build_object('ok',false,'error','Unknown market quote cache action.');
end $$;

create or replace function client_save_settings(p_token uuid,p_settings jsonb) returns jsonb language plpgsql security definer set search_path=public as $$
declare a accounts;
begin
 select * into a from _acct(p_token);
 if a.id is null or a.status<>'active' then return jsonb_build_object('ok',false,'error','Not allowed.'); end if;
 begin
  if coalesce(jsonb_typeof(p_settings),'')<>'object' or coalesce(jsonb_typeof(p_settings->'ins'),'')<>'array'
   or not (p_settings->'ins') <@ '["EURUSD","GBPUSD","USDJPY","USDCHF","USDCAD","AUDUSD","NZDUSD","EURJPY","GBPJPY","EURGBP","XAUUSD","XAGUSD","BTCUSD","ETHUSD"]'::jsonb
   or coalesce((p_settings->>'lot')::numeric,0) not between 0.01 and 100 or coalesce((p_settings->>'max')::int,0) not between 1 and 20
   or coalesce((p_settings->>'ops')::int,0) not between 1 and 20 or coalesce((p_settings->>'tp')::numeric,0) < 1 then
   return jsonb_build_object('ok',false,'error','Settings out of range.'); end if;
  update accounts set settings=jsonb_build_object('lot',(p_settings->>'lot')::numeric,'ref',coalesce((p_settings->>'ref')::numeric,1000),'max',(p_settings->>'max')::int,'ops',(p_settings->>'ops')::int,
   'tp',(p_settings->>'tp')::numeric,'cd',coalesce((p_settings->>'cd')::numeric,0),'grp',coalesce((p_settings->>'grp')::boolean,true),'ins',p_settings->'ins') where id=a.id;
 exception when others then
  return jsonb_build_object('ok',false,'error','Settings out of range.');
 end;
 return jsonb_build_object('ok',true);
end $$;

create or replace function client_set_run(p_token uuid,p_run boolean) returns jsonb language plpgsql security definer set search_path=public as $$
declare a accounts; d numeric;
begin
 select * into a from _acct(p_token);
 if a.id is null or a.status<>'active' then return jsonb_build_object('ok',false); end if;
 if a.demo_mode or a.simulation_mode then
  d:=coalesce((a.settings->>'ref')::numeric,1000);
  insert into demo_state(account_id,run,deposit,balance,equity) values(a.id,coalesce(p_run,false),d,d,d)
   on conflict(account_id) do update set run=excluded.run,updated_at=now();
  return jsonb_build_object('ok',true,'demo_mode',a.demo_mode,'simulation_mode',a.simulation_mode);
 end if;
 update accounts set run=coalesce(p_run,false), cmd=case when p_run then cmd else 'close_all' end where id=a.id;
 return jsonb_build_object('ok',true);
end $$;

create or replace function admin_set_demo_mode(p_account_id text,p_demo_mode boolean) returns jsonb language plpgsql security definer set search_path=public as $$
declare a accounts; d demo_state; seed_balance numeric; realized numeric;
begin
 if not is_admin() then return jsonb_build_object('ok',false,'error','Administrator access required.'); end if;
 select * into a from accounts where id=p_account_id for update;
 if a.id is null then return jsonb_build_object('ok',false,'error','Account not found.'); end if;
 if a.simulation_mode then return jsonb_build_object('ok',false,'error','Disable the EA simulation placeholder before changing demo mode.'); end if;
 seed_balance:=coalesce((a.settings->>'ref')::numeric,1000);
 if a.demo_mode and not coalesce(p_demo_mode,false) then
  select * into d from demo_state where account_id=a.id for update;
  if d.account_id is not null then
   select coalesce(sum(profit),0) into realized from demo_positions where account_id=a.id;
   insert into demo_trades(account_id,ticket,sym,side,lots,profit,closed_at)
    select account_id,ticket,sym,side,lots,profit,now() from demo_positions where account_id=a.id
    on conflict(account_id,ticket) do update set profit=excluded.profit,closed_at=excluded.closed_at;
   update demo_state set run=false,balance=balance+realized,equity=balance+realized,updated_at=now() where account_id=a.id;
   delete from demo_positions where account_id=a.id;
  end if;
 end if;
 update accounts set demo_mode=coalesce(p_demo_mode,false),simulation_mode=false,run=false,cmd='close_all' where id=a.id;
 insert into demo_state(account_id,run,deposit,balance,equity) values(a.id,coalesce(p_demo_mode,false),seed_balance,seed_balance,seed_balance)
  on conflict(account_id) do update set run=coalesce(p_demo_mode,false),updated_at=now();
 return jsonb_build_object('ok',true,'demo_mode',coalesce(p_demo_mode,false));
end $$;

create or replace function admin_set_live_simulation(p_account_id text,p_enabled boolean) returns jsonb language plpgsql security definer set search_path=public as $$
declare a accounts; d demo_state; seed_balance numeric; realized numeric;
begin
 if not is_admin() then return jsonb_build_object('ok',false,'error','Administrator access required.'); end if;
 select * into a from accounts where id=p_account_id for update;
 if a.id is null then return jsonb_build_object('ok',false,'error','Account not found.'); end if;
 if a.demo_mode then return jsonb_build_object('ok',false,'error','Disable demo mode before using the live-mode simulation placeholder.'); end if;
 if coalesce(p_enabled,false) and a.status<>'active' then
  return jsonb_build_object('ok',false,'error','Only active accounts can use the simulation placeholder.');
 end if;
 if coalesce(p_enabled,false) and exists(select 1 from positions where account_id=a.id) then
  return jsonb_build_object('ok',false,'error','Close reported live EA positions before enabling the simulation placeholder.');
 end if;
 seed_balance:=coalesce((a.settings->>'ref')::numeric,1000);
 if coalesce(p_enabled,false) then
  insert into demo_state(account_id,run,deposit,balance,equity) values(a.id,true,seed_balance,seed_balance,seed_balance)
   on conflict(account_id) do update set run=true,updated_at=now();
 else
  select * into d from demo_state where account_id=a.id for update;
  if d.account_id is not null then
   select coalesce(sum(profit),0) into realized from demo_positions where account_id=a.id;
   insert into demo_trades(account_id,ticket,sym,side,lots,profit,closed_at)
    select account_id,ticket,sym,side,lots,profit,now() from demo_positions where account_id=a.id
    on conflict(account_id,ticket) do update set profit=excluded.profit,closed_at=excluded.closed_at;
   update demo_state set run=false,balance=balance+realized,equity=balance+realized,updated_at=now() where account_id=a.id;
   delete from demo_positions where account_id=a.id;
  else
   insert into demo_state(account_id,run,deposit,balance,equity) values(a.id,false,seed_balance,seed_balance,seed_balance);
  end if;
 end if;
 update accounts set simulation_mode=coalesce(p_enabled,false),run=false,cmd='close_all' where id=a.id;
 return jsonb_build_object('ok',true,'simulation_mode',coalesce(p_enabled,false));
end $$;

create or replace function admin_set_demo_run(p_account_id text,p_run boolean) returns jsonb language plpgsql security definer set search_path=public as $$
declare a accounts; d numeric;
begin
 if not is_admin() then return jsonb_build_object('ok',false,'error','Administrator access required.'); end if;
 select * into a from accounts where id=p_account_id for update;
 if a.id is null or not (a.demo_mode or a.simulation_mode) or a.status<>'active' then
  return jsonb_build_object('ok',false,'error','Active simulated account not found.');
 end if;
 d:=coalesce((a.settings->>'ref')::numeric,1000);
 insert into demo_state(account_id,run,deposit,balance,equity) values(a.id,coalesce(p_run,false),d,d,d)
  on conflict(account_id) do update set run=excluded.run,updated_at=now();
 return jsonb_build_object('ok',true,'run',coalesce(p_run,false));
end $$;

create or replace function admin_close_demo_positions(p_account_id text) returns jsonb language plpgsql security definer set search_path=public as $$
declare a accounts; d demo_state; realized numeric;
begin
 if not is_admin() then return jsonb_build_object('ok',false,'error','Administrator access required.'); end if;
 select * into a from accounts where id=p_account_id for update;
 if a.id is null or not (a.demo_mode or a.simulation_mode) then return jsonb_build_object('ok',false,'error','Active simulated account not found.'); end if;
 select * into d from demo_state where account_id=a.id for update;
 if d.account_id is null then
  realized:=0; d.balance:=coalesce((a.settings->>'ref')::numeric,1000);
  insert into demo_state(account_id,run,deposit,balance,equity) values(a.id,false,d.balance,d.balance,d.balance)
   returning * into d;
 else
  select coalesce(sum(profit),0) into realized from demo_positions where account_id=a.id;
 end if;
 insert into demo_trades(account_id,ticket,sym,side,lots,profit,closed_at)
  select account_id,ticket,sym,side,lots,profit,now() from demo_positions where account_id=a.id
  on conflict(account_id,ticket) do update set profit=excluded.profit,closed_at=excluded.closed_at;
 update demo_state set run=false,balance=balance+coalesce(realized,0),equity=balance+coalesce(realized,0),updated_at=now() where account_id=a.id;
 delete from demo_positions where account_id=a.id;
 return jsonb_build_object('ok',true);
end $$;

create or replace function client_demo_report_shared(p_token uuid,p_balance numeric,p_equity numeric,p_positions jsonb,p_trades jsonb,p_simulator_id text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare a accounts; x jsonb; d demo_state; seed_balance numeric;
begin
 select * into a from _acct(p_token);
 if a.id is null then
  return jsonb_build_object('ok',false,'error','Client session is not valid.');
 end if;
 select * into a from accounts where id=a.id for update;
 if a.status<>'active' or not (a.demo_mode or a.simulation_mode) then
  return jsonb_build_object('ok',false,'error','Simulation is not enabled for this account.');
 end if;
 if coalesce(jsonb_typeof(p_positions),'')<>'array' or coalesce(jsonb_typeof(p_trades),'')<>'array'
  or p_balance is null or p_equity is null then
  return jsonb_build_object('ok',false,'error','Invalid demo report.');
 end if;
 if jsonb_array_length(p_positions)>200 or jsonb_array_length(p_trades)>500 then
  return jsonb_build_object('ok',false,'error','Demo report is too large.');
 end if;
 if exists(select 1 from jsonb_array_elements(p_positions) as elements(item)
   where jsonb_typeof(item)<>'object' or coalesce(item->>'ticket','')='' or coalesce(item->>'sym','') not in
    ('EURUSD','GBPUSD','USDJPY','USDCHF','USDCAD','AUDUSD','NZDUSD','EURJPY','GBPJPY','EURGBP','XAUUSD','XAGUSD','BTCUSD','ETHUSD')
    or coalesce(item->>'side','') not in ('BUY','SELL')
    or coalesce(item->>'lots','') !~ '^[0-9]+([.][0-9]+)?$'
    or coalesce(item->>'open','') !~ '^[0-9]+([.][0-9]+)?$'
    or coalesce(item->>'mark','') !~ '^[0-9]+([.][0-9]+)?$'
    or coalesce(item->>'profit','') !~ '^-?[0-9]+([.][0-9]+)?$'
    or coalesce(item->>'life','') !~ '^[0-9]+$'
    or coalesce(jsonb_typeof(item->'simulation_win'),'null') not in ('boolean','null')) then
  return jsonb_build_object('ok',false,'error','Invalid demo position data.');
 end if;
 if exists(select 1 from jsonb_array_elements(p_trades) as elements(item)
   where jsonb_typeof(item)<>'object' or coalesce(item->>'ticket','')='' or coalesce(item->>'sym','') not in
    ('EURUSD','GBPUSD','USDJPY','USDCHF','USDCAD','AUDUSD','NZDUSD','EURJPY','GBPJPY','EURGBP','XAUUSD','XAGUSD','BTCUSD','ETHUSD')
    or coalesce(item->>'side','') not in ('BUY','SELL')
    or coalesce(item->>'lots','') !~ '^[0-9]+([.][0-9]+)?$'
    or coalesce(item->>'pl','') !~ '^-?[0-9]+([.][0-9]+)?$') then
  return jsonb_build_object('ok',false,'error','Invalid demo trade data.');
 end if;
 select * into d from demo_state where account_id=a.id for update;
 if d.account_id is null then
  seed_balance:=coalesce((a.settings->>'ref')::numeric,1000);
  insert into demo_state(account_id,run,deposit,balance,equity) values(a.id,false,seed_balance,p_balance,p_equity)
   on conflict(account_id) do nothing;
  select * into d from demo_state where account_id=a.id for update;
 end if;
 if d.simulation_writer is distinct from p_simulator_id or d.simulation_writer_until is null or d.simulation_writer_until<=now() then
  return jsonb_build_object('ok',false,'error','This client is not the active shared-simulation writer.');
 end if;
 if not d.run and jsonb_array_length(p_positions)>0 then
  return jsonb_build_object('ok',false,'error','The demo engine was stopped by the administrator.');
 end if;
 update demo_state set balance=p_balance,equity=p_equity,updated_at=now() where account_id=a.id returning * into d;
 delete from demo_positions where account_id=a.id;
 for x in select value from jsonb_array_elements(p_positions) loop
  insert into demo_positions(account_id,ticket,sym,side,lots,open_price,mark,profit,life_ms,opened_at,simulation_win)
   values(a.id,x->>'ticket',x->>'sym',x->>'side',(x->>'lots')::numeric,(x->>'open')::numeric,(x->>'mark')::numeric,(x->>'profit')::numeric,(x->>'life')::integer,coalesce((x->>'t')::timestamptz,now()),
    case when jsonb_typeof(x->'simulation_win')='boolean' then (x->>'simulation_win')::boolean else null end);
 end loop;
 for x in select value from jsonb_array_elements(p_trades) loop
  insert into demo_trades(account_id,ticket,sym,side,lots,profit,closed_at)
   values(a.id,x->>'ticket',x->>'sym',x->>'side',(x->>'lots')::numeric,(x->>'pl')::numeric,coalesce((x->>'t')::timestamptz,now()))
   on conflict(account_id,ticket) do update set sym=excluded.sym,side=excluded.side,lots=excluded.lots,profit=excluded.profit,closed_at=excluded.closed_at;
 end loop;
 return jsonb_build_object('ok',true,'run',d.run,'demo_updated_at',d.updated_at);
end $$;

create or replace function client_claim_simulation(p_token uuid,p_simulator_id text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare a accounts; d demo_state; seed_balance numeric;
begin
 select * into a from _acct(p_token);
 if a.id is null then
  return jsonb_build_object('ok',false,'error','Client session is not valid.');
 end if;
 select * into a from accounts where id=a.id for update;
 if a.status<>'active' or not (a.demo_mode or a.simulation_mode) then
  return jsonb_build_object('ok',false,'error','Simulation is not enabled for this account.');
 end if;
 if coalesce(p_simulator_id,'') !~ '^[A-Za-z0-9_-]{16,80}$' then
  return jsonb_build_object('ok',false,'error','Invalid simulation client identifier.');
 end if;
 seed_balance:=coalesce((a.settings->>'ref')::numeric,1000);
 insert into demo_state(account_id,run,deposit,balance,equity) values(a.id,false,seed_balance,seed_balance,seed_balance)
  on conflict(account_id) do nothing;
 select * into d from demo_state where account_id=a.id for update;
 if d.simulation_writer is null or d.simulation_writer_until is null
  or d.simulation_writer_until<=now() or d.simulation_writer=p_simulator_id then
  update demo_state set simulation_writer=p_simulator_id,
   simulation_writer_until=now()+interval '15 seconds'
   where account_id=a.id;
  return jsonb_build_object('ok',true,'writer',true);
 end if;
 return jsonb_build_object('ok',true,'writer',false);
end $$;

-- Older clients use their session token as the renewable writer identity.
create or replace function client_demo_report(p_token uuid,p_balance numeric,p_equity numeric,p_positions jsonb,p_trades jsonb)
returns jsonb language plpgsql security definer set search_path=public as $$
declare claim jsonb;
begin
 claim:=client_claim_simulation(p_token,p_token::text);
 if not coalesce((claim->>'ok')::boolean,false) then return claim; end if;
 if not coalesce((claim->>'writer')::boolean,false) then
  return jsonb_build_object('ok',true,'writer',false);
 end if;
 return client_demo_report_shared(p_token,p_balance,p_equity,p_positions,p_trades,p_token::text);
end $$;

create or replace function client_set_simulation_run(p_token uuid,p_run boolean) returns jsonb language plpgsql security definer set search_path=public as $$
declare a accounts; d numeric; realized numeric;
begin
 select * into a from _acct(p_token);
 if a.id is null then return jsonb_build_object('ok',false,'error','Client session is not valid.'); end if;
 select * into a from accounts where id=a.id for update;
 if a.status<>'active' or not (a.demo_mode or a.simulation_mode) then
  return jsonb_build_object('ok',false,'error','Simulation is no longer enabled for this account.');
 end if;
 d:=coalesce((a.settings->>'ref')::numeric,1000);
 if coalesce(p_run,false) then
  insert into demo_state(account_id,run,deposit,balance,equity) values(a.id,true,d,d,d)
   on conflict(account_id) do update set run=true,updated_at=now();
  return jsonb_build_object('ok',true,'run',true);
 end if;
 select coalesce(sum(profit),0) into realized from demo_positions where account_id=a.id;
 insert into demo_trades(account_id,ticket,sym,side,lots,profit,closed_at)
  select account_id,ticket,sym,side,lots,profit,now() from demo_positions where account_id=a.id
  on conflict(account_id,ticket) do update set sym=excluded.sym,side=excluded.side,lots=excluded.lots,profit=excluded.profit,closed_at=excluded.closed_at;
 insert into demo_state(account_id,run,deposit,balance,equity) values(a.id,false,d,d+realized,d+realized)
  on conflict(account_id) do update set run=false,balance=demo_state.balance+realized,
   equity=demo_state.balance+realized,updated_at=now();
 delete from demo_positions where account_id=a.id;
 return jsonb_build_object('ok',true,'run',false);
end $$;

-- trading bot (MT4/MT5 EA) endpoints
create or replace function ea_poll(p_no text,p_server text,p_code text) returns jsonb language plpgsql security definer set search_path=public as $$
declare a accounts; c text;
begin
 a:=_auth(p_no,p_server,p_code);
 if a.id is null then return jsonb_build_object('ok',false); end if;
 select * into a from accounts where id=a.id for update;
 if a.id is null then return jsonb_build_object('ok',false); end if;
 c:=a.cmd; update accounts set cmd=null,last_seen=now() where id=a.id;
 return jsonb_build_object('ok',true,'run',(a.run and a.status='active' and not a.demo_mode and not a.simulation_mode),'demo_mode',a.demo_mode,'simulation_mode',a.simulation_mode,'settings',a.settings,'cmd',case when a.status<>'active' or a.demo_mode or a.simulation_mode then 'close_all' else c end);
end $$;

create or replace function ea_report(p_no text,p_server text,p_code text,p_balance numeric,p_equity numeric,p_positions jsonb default '[]',p_trades jsonb default '[]') returns jsonb language plpgsql security definer set search_path=public as $$
declare a accounts; x jsonb;
begin
 a:=_auth(p_no,p_server,p_code);
 if a.id is null then return jsonb_build_object('ok',false); end if;
 select * into a from accounts where id=a.id for update;
 if a.id is null then return jsonb_build_object('ok',false); end if;
 if a.demo_mode or a.simulation_mode then return jsonb_build_object('ok',true,'ignored',true,'error','Demo or simulation mode is active; live EA reports are ignored.'); end if;
 begin
  if jsonb_array_length(coalesce(p_positions,'[]'::jsonb))>200 or jsonb_array_length(coalesce(p_trades,'[]'::jsonb))>500 then
   return jsonb_build_object('ok',false,'error','Payload too large.'); end if;
  delete from positions where account_id=a.id;
  for x in select value from jsonb_array_elements(coalesce(p_positions,'[]'::jsonb)) loop
   insert into positions(account_id,ticket,sym,side,lots,open_price,mark,profit,opened_at) values(a.id,x->>'ticket',x->>'sym',x->>'side',(x->>'lots')::numeric,(x->>'open')::numeric,(x->>'mark')::numeric,(x->>'profit')::numeric,coalesce((x->>'t')::timestamptz,now()));
  end loop;
  for x in select value from jsonb_array_elements(coalesce(p_trades,'[]'::jsonb)) loop
   insert into trades(account_id,ticket,sym,side,lots,profit,closed_at) values(a.id,x->>'ticket',x->>'sym',x->>'side',(x->>'lots')::numeric,(x->>'profit')::numeric,coalesce((x->>'t')::timestamptz,now())) on conflict (account_id,ticket) do nothing;
  end loop;
  update accounts set balance=p_balance,equity=p_equity,deposit=case when deposit=0 then p_balance else deposit end,
   closed=(select count(*) from trades where account_id=a.id),wins=(select count(*) from trades where account_id=a.id and profit>0),last_seen=now() where id=a.id;
 exception when others then
  return jsonb_build_object('ok',false,'error','Bad payload.');
 end;
 return jsonb_build_object('ok',true);
end $$;

-- table access for the admin app (RLS still limits rows to admins); needed if 'Grant API access to new tables' was left off
grant select,insert,update,delete on accounts,positions,trades to authenticated;
grant select on admins to authenticated;
grant select on demo_state,demo_positions,demo_trades to authenticated;
grant select on app_config to anon,authenticated;
grant update on app_config to authenticated;

revoke all on function admin_set_demo_mode(text,boolean) from public,anon;
revoke all on function admin_set_demo_run(text,boolean) from public,anon;
revoke all on function admin_close_demo_positions(text) from public,anon;
revoke all on function admin_set_live_simulation(text,boolean) from public,anon;
revoke all on function admin_rotate_access_code(text,text) from public,anon;
grant execute on function admin_set_demo_mode(text,boolean) to authenticated;
grant execute on function admin_set_demo_run(text,boolean) to authenticated;
grant execute on function admin_close_demo_positions(text) to authenticated;
grant execute on function admin_set_live_simulation(text,boolean) to authenticated;
grant execute on function admin_rotate_access_code(text,text) to authenticated;
revoke all on function client_demo_report(uuid,numeric,numeric,jsonb,jsonb) from public;
revoke all on function client_demo_report_shared(uuid,numeric,numeric,jsonb,jsonb,text) from public;
revoke all on function client_claim_simulation(uuid,text) from public;
revoke all on function simulation_market_quotes_cache(text,text,jsonb,uuid) from public,anon,authenticated;
grant execute on function simulation_market_quotes_cache(text,text,jsonb,uuid) to service_role;

grant execute on function client_login(text,text,text), client_state(uuid), client_save_settings(uuid,jsonb), client_set_run(uuid,boolean), client_set_simulation_run(uuid,boolean),
 client_demo_report(uuid,numeric,numeric,jsonb,jsonb), client_demo_report_shared(uuid,numeric,numeric,jsonb,jsonb,text), client_claim_simulation(uuid,text),
 ea_poll(text,text,text), ea_report(text,text,text,numeric,numeric,jsonb,jsonb) to anon, authenticated;

-- AFTER creating your admin user (Authentication > Users > Add user), run this with your email:
-- insert into admins(user_id) select id from auth.users where email='you@example.com';
