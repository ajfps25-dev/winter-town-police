begin;
alter table public.members add column mid uuid not null default gen_random_uuid();
create unique index members_mid on public.members(mid);
update public.decisions d set old=d.old||jsonb_build_object('mid',coalesce((select mid from public.members where cs=coalesce(d.after,d.old)->>'cs'),gen_random_uuid())) where d.old is not null;
update public.decisions d set after=d.after||jsonb_build_object('mid',coalesce(d.old->>'mid',(select mid::text from public.members where cs=d.after->>'cs'),gen_random_uuid()::text)) where d.after is not null;
update public.requests q set old=q.old||jsonb_build_object('mid',(select mid from public.members where cs=q.target)) where q.old is not null and q.state='pending';
create table public.bot_config(key text primary key,value text not null);
create table public.role_map(name text primary key,role_id text not null check(role_id ~ '^[0-9]{15,22}$'));
create table public.discord_links(mid uuid primary key,discord_id text not null unique check(discord_id ~ '^[0-9]{15,22}$'));
create table public.bot_jobs(id bigint generated always as identity primary key,dec_id bigint,kind text not null check(kind in('msg','roles')),room text,mid uuid,data jsonb not null,add_names text[] not null default '{}',remove_names text[] not null default '{}',state text not null default 'new' check(state in('new','busy','done','failed','undo','undone')),tries int not null default 0,channel_id text,msg_id text,applied jsonb,error text,at timestamptz not null default now(),touched timestamptz not null default now());
do $$declare t text; begin foreach t in array array['bot_config','role_map','discord_links','bot_jobs'] loop
execute format('alter table public.%I enable row level security',t); execute format('revoke all on public.%I from anon,authenticated',t); execute format('grant select,insert,update,delete on public.%I to service_role',t); end loop; end$$;
grant select on public.members,public.accounts,public.ranks to service_role;
grant select on public.discord_links,public.bot_jobs to authenticated; grant insert,update,delete on public.discord_links to authenticated;
create policy r on public.discord_links for select to authenticated using((select private.is_staff()));
create policy i on public.discord_links for insert to authenticated with check((select private.lvl())<=2);
create policy u on public.discord_links for update to authenticated using((select private.lvl())<=2) with check((select private.lvl())<=2);
create policy d on public.discord_links for delete to authenticated using((select private.lvl())<=2);
create policy r on public.bot_jobs for select to authenticated using((select private.is_staff()));
create function private.names(m public.members) returns text[] language sql immutable set search_path='' as $$select case when m.cs is null then '{}'::text[] else array_remove(array_remove(array[m.rank,nullif(m.sec,''),case when m.commander then 'Wing Commander' end]||coalesce(string_to_array(nullif(m.wings,''),','),'{}')||coalesce(string_to_array(nullif(m.managers,''),','),'{}'),null),'-') end$$;
create function private.bot_on() returns boolean language sql stable security definer set search_path='' as $$select exists(select 1 from public.bot_config where key='guild')$$;
create function private.roles_job(did bigint,m public.members,z public.members,extra text[]) returns void language plpgsql security definer set search_path='' as $$
declare a text[]:=private.names(m); b text[]:=private.names(z); p text[]; q text[]; begin
if not private.bot_on() then return; end if;
select coalesce(array_agg(v),'{}') into p from unnest(b||coalesce(extra,'{}')) v where not v=any(a);
select coalesce(array_agg(v),'{}') into q from unnest(a) v where not v=any(b);
if p='{}' and q='{}' then return; end if;
insert into public.bot_jobs(dec_id,kind,mid,data,add_names,remove_names) values(did,'roles',coalesce(z.mid,m.mid),jsonb_build_object('who',coalesce(z.cs,m.cs)||' | '||coalesce(z."char",m."char"),'keep',to_jsonb(b)),p,q); end$$;
create or replace function private.note(did bigint,person text,typ text,det text,room text,val text,reason text,byn text,app text) returns void language plpgsql security definer set search_path='' as $$
declare r text:=coalesce(nullif(btrim(reason),''),'قرار إداري'); g uuid; begin
insert into public.log(who,type,note,dec_id,exec) values(left(person,60),typ,left(det,240)||case when nullif(btrim(reason),'') is not null then ' | السبب: '||left(r,120) else '' end||' — بقرار: '||byn||case when app<>'' then ' · اعتماد: '||app else '' end,did,auth.uid());
if room is null then return; end if;
if private.bot_on() then select coalesce(d.old->>'mid',(select mid::text from public.members where cs=split_part(person,' · ',1)))::uuid into g from public.decisions d where d.id=did;
insert into public.bot_jobs(dec_id,kind,room,mid,data) values(did,'msg',room,g,jsonb_build_object('who',replace(person,' · ',' | '),'val',val,'reason',r,'by',byn,'app',app)); return; end if;
perform private.post(room,did,'> **Officer :** '||replace(person,' · ',' | ')||E'\n> **'||case room when 'warn' then 'Warning' else 'Rank' end||' :** '||val||E'\n> **Reason :** '||r||E'\n> **Issued By :** Internal Affairs (I.A) | '||byn||case when app<>'' then E'\n> **Approved By :** '||app else '' end); end$$;
create function private.on_decision() returns trigger language plpgsql security definer set search_path='' as $$
declare m public.members; z public.members; begin
if new.kind='action' then return null; end if;
if new.old is not null then m:=jsonb_populate_record(null::public.members,new.old); end if;
if new.after is not null then z:=jsonb_populate_record(null::public.members,new.after); end if;
if tg_op='INSERT' and new.kind='fire' or tg_op='UPDATE' and old.after is null and new.after is not null then perform private.roles_job(new.id,m,z,null); end if; return null; end$$;
create trigger on_decision after insert or update on public.decisions for each row execute function private.on_decision();
create function private.on_strike() returns trigger language plpgsql security definer set search_path='' as $$
declare m public.members; c text; j jsonb; begin
if new.type like 'إنذار%' and new.dec_id is not null then c:=substring(new.note from 'Strike ([0-9]+)'); select d.old into j from public.decisions d where d.id=new.dec_id; m:=jsonb_populate_record(null::public.members,j);
perform private.roles_job(new.dec_id,m,m,array['Police Warn '||c]); end if; return null; end$$;
create trigger on_strike after insert on public.log for each row execute function private.on_strike();
create function private.on_undo() returns trigger language plpgsql security definer set search_path='' as $$begin
if old.undone_at is null and new.undone_at is not null then
update public.bot_jobs set state='undone' where dec_id=new.id and state in('new','failed') and applied is null and msg_id is null;
update public.bot_jobs set tries=case when state='busy' then 1 else 0 end,touched=now(),state='undo' where dec_id=new.id and state<>'undone'; end if; return null; end$$;
create trigger on_undo after update on public.decisions for each row execute function private.on_undo();
create function public.bot_claim() returns setof public.bot_jobs language sql security definer set search_path='' as $$
update public.bot_jobs j set state=case when j.state='undo' then 'undo' else 'busy' end,tries=tries+1,touched=now() where id in(select id from public.bot_jobs where tries<6 and ((state='new') or (state in('busy','undo') and (tries=0 or touched<now()-interval '40 seconds'))) order by id limit 15 for update skip locked) returning j.*$$;
revoke all on function private.names(public.members),private.bot_on(),private.roles_job(bigint,public.members,public.members,text[]),private.on_decision(),private.on_strike(),private.on_undo(),public.bot_claim() from public,anon,authenticated;
grant execute on function public.bot_claim() to service_role;
commit;
select 'تم بنجاح' as result,(select count(distinct mid) from public.members) as members;
