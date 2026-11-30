-- Scalpin EA: Supabase setup v2. Safe to re-run. Paste into Supabase > SQL Editor > Run.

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
create table if not exists positions(id bigint generated always as identity primary key, account_id text not null references accounts(id) on delete cascade,
 ticket text, sym text, side text, lots numeric, open_price numeric, mark numeric, profit numeric, opened_at timestamptz default now());
create table if not exists trades(id bigint generated always as identity primary key, account_id text not null references accounts(id) on delete cascade,
 ticket text, sym text, side text, lots numeric, profit numeric, closed_at timestamptz default now(), unique(account_id,ticket));
create table if not exists admins(user_id uuid primary key references auth.users(id) on delete cascade);
create table if not exists client_sessions(token uuid primary key default gen_random_uuid(), account_id text not null references accounts(id) on delete cascade, created_at timestamptz default now());
alter table client_sessions add column if not exists expires_at timestamptz not null default now()+interval '30 days';
create table if not exists login_fails(key text primary key, n int not null default 0, first_at timestamptz not null default now());
create index if not exists positions_acct on positions(account_id);
create index if not exists trades_acct_time on trades(account_id, closed_at desc);

alter table accounts enable row level security; alter table positions enable row level security; alter table trades enable row level security;
alter table admins enable row level security; alter table client_sessions enable row level security; alter table login_fails enable row level security;

create or replace function is_admin() returns boolean language sql security definer stable set search_path=public as $$ select exists(select 1 from admins where user_id=auth.uid()) $$;
drop policy if exists adm_accounts on accounts;  create policy adm_accounts  on accounts  for all to authenticated using(is_admin()) with check(is_admin());
drop policy if exists adm_positions on positions; create policy adm_positions on positions for all to authenticated using(is_admin()) with check(is_admin());
drop policy if exists adm_trades on trades;       create policy adm_trades    on trades    for all to authenticated using(is_admin()) with check(is_admin());
drop policy if exists own_admin on admins;        create policy own_admin     on admins    for select to authenticated using(user_id=auth.uid());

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
 return jsonb_build_object('ok',true,'token',t,'name',a.name);
end $$;

create or replace function client_state(p_token uuid) returns jsonb language plpgsql security definer set search_path=public as $$
declare a accounts;
begin
 select * into a from _acct(p_token);
 if a.id is null then return jsonb_build_object('ok',false,'error','session'); end if;
 return jsonb_build_object('ok',true,'status',a.status,'run',a.run,'settings',a.settings,'deposit',a.deposit,'balance',a.balance,'equity',a.equity,'closed',a.closed,'wins',a.wins,
  'positions',coalesce((select jsonb_agg(jsonb_build_object('sym',sym,'side',side,'lots',lots,'open',open_price,'mark',mark,'profit',profit,'t',opened_at) order by opened_at desc) from positions where account_id=a.id),'[]'::jsonb),
  'trades',coalesce((select jsonb_agg(x) from (select jsonb_build_object('sym',sym,'side',side,'lots',lots,'pl',profit,'t',closed_at) x from trades where account_id=a.id order by closed_at desc limit 60) q),'[]'::jsonb));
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
declare a accounts;
begin
 select * into a from _acct(p_token);
 if a.id is null or a.status<>'active' then return jsonb_build_object('ok',false); end if;
 update accounts set run=coalesce(p_run,false), cmd=case when p_run then cmd else 'close_all' end where id=a.id;
 return jsonb_build_object('ok',true);
end $$;

-- trading bot (MT4/MT5 EA) endpoints
create or replace function ea_poll(p_no text,p_server text,p_code text) returns jsonb language plpgsql security definer set search_path=public as $$
declare a accounts; c text;
begin
 a:=_auth(p_no,p_server,p_code);
 if a.id is null then return jsonb_build_object('ok',false); end if;
 c:=a.cmd; update accounts set cmd=null,last_seen=now() where id=a.id;
 return jsonb_build_object('ok',true,'run',(a.run and a.status='active'),'settings',a.settings,'cmd',case when a.status<>'active' then 'close_all' else c end);
end $$;

create or replace function ea_report(p_no text,p_server text,p_code text,p_balance numeric,p_equity numeric,p_positions jsonb default '[]',p_trades jsonb default '[]') returns jsonb language plpgsql security definer set search_path=public as $$
declare a accounts; x jsonb;
begin
 a:=_auth(p_no,p_server,p_code);
 if a.id is null then return jsonb_build_object('ok',false); end if;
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

grant execute on function client_login(text,text,text), client_state(uuid), client_save_settings(uuid,jsonb), client_set_run(uuid,boolean),
 ea_poll(text,text,text), ea_report(text,text,text,numeric,numeric,jsonb,jsonb) to anon, authenticated;

-- AFTER creating your admin user (Authentication > Users > Add user), run this with your email:
-- insert into admins(user_id) select id from auth.users where email='you@example.com';
