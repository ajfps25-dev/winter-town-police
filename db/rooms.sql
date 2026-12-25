begin;
drop trigger if exists to_discord on public.log;
drop function if exists private.log_to_discord(); drop function if exists private.send_discord(text,text,text);
drop function if exists public.webhook(text); drop function if exists private.do_webhook(text);
delete from private.settings where key='webhook';
alter table public.log add column dec_id bigint,add column exec uuid;
create table public.decisions(id bigint generated always as identity primary key,at timestamptz not null default now(),kind text not null,who text not null,exec uuid not null,old jsonb,after jsonb,undone_by text,undone_at timestamptz);
alter table public.decisions enable row level security;
revoke all on public.decisions from anon,authenticated;
grant select on public.decisions to authenticated;
create policy r on public.decisions for select to authenticated using((select private.is_staff()));
create table private.messages(id bigint generated always as identity primary key,dec_id bigint,url text not null,body jsonb not null,req bigint,msg text,tries int not null default 0,want_delete boolean not null default false,deleted boolean not null default false,at timestamptz not null default now());
alter table private.messages enable row level security;
revoke all on private.messages from public,anon,authenticated;
create function private.post(room text,did bigint,content text) returns void language plpgsql security definer set search_path='' as $$
declare u text; b jsonb; q bigint; begin
select value into u from private.settings where key=room; if u is null then return; end if;
b:=jsonb_build_object('username','Internal Affairs (I.A)','avatar_url','https://ajfps25-dev.github.io/winter-town-police/img/logo.jpg','content',left(content,1900),'allowed_mentions',jsonb_build_object('parse','[]'::jsonb));
begin q:=net.http_post(url:=u||'?wait=true',body:=b,headers:='{"Content-Type":"application/json"}'::jsonb); exception when others then q:=null; end;
insert into private.messages(dec_id,url,body,req) values(did,u,b,q); end$$;
create function private.do_sync() returns void language plpgsql security definer set search_path='' as $$
declare m record; s int; c text; q bigint; begin
if private.lvl()>3 then return; end if;
if not pg_try_advisory_xact_lock(78) then return; end if;
for m in select * from private.messages where msg is null and req is not null and not deleted and at>now()-interval '6 hours' order by id limit 50 loop
s:=null; select status_code,content into s,c from net._http_response where id=m.req;
if s between 200 and 299 then update private.messages set msg=c::jsonb->>'id' where id=m.id;
elsif s is not null and (s=429 or s>=500) and m.tries<5 and not m.want_delete then q:=net.http_post(url:=m.url||'?wait=true',body:=m.body,headers:='{"Content-Type":"application/json"}'::jsonb); update private.messages set req=q,tries=tries+1 where id=m.id; end if; end loop;
for m in select * from private.messages where want_delete and not deleted and msg is not null limit 20 loop
perform net.http_delete(url:=m.url||'/messages/'||m.msg); update private.messages set deleted=true where id=m.id; end loop;
exception when others then null; end$$;
create function private.note(did bigint,person text,typ text,det text,room text,val text,reason text,byn text,app text) returns void language plpgsql security definer set search_path='' as $$
declare r text:=coalesce(nullif(btrim(reason),''),'قرار إداري'); begin
insert into public.log(who,type,note,dec_id,exec) values(left(person,60),typ,left(det,240)||case when nullif(btrim(reason),'') is not null then ' | السبب: '||left(r,120) else '' end||' — بقرار: '||byn||case when app<>'' then ' · اعتماد: '||app else '' end,did,auth.uid());
if room is not null then perform private.post(room,did,'> **Officer :** '||replace(person,' · ',' | ')||E'\n> **'||case room when 'warn' then 'Warning' else 'Rank' end||' :** '||val||E'\n> **Reason :** '||r||E'\n> **Issued By :** Internal Affairs (I.A) | '||byn||case when app<>'' then E'\n> **Approved By :** '||app else '' end); end if; end$$;
drop function private.apply(text,text,jsonb,text,int);
create function private.apply(k text,t text,n jsonb,byn text,app text,l int) returns void language plpgsql security definer set search_path='' as $$
declare m public.members; z public.members; w text; x text; y text; c int; did bigint; rs text:=left(coalesce(n->>'reason',''),300); p text[]; begin
if k<>'add' then select * into m from public.members where cs=t for update; if not found then raise exception 'stale'; end if; end if;
if k in('add','edit') and not exists(select 1 from public.ranks where name=n->>'rank') then raise exception 'bad rank'; end if;
w:=case when k in('add','edit') then (n->>'cs')||' · '||(n->>'char') else t||' · '||m."char" end;
insert into public.decisions(kind,who,exec,old) values(k,left(w,80),auth.uid(),case when k<>'add' then to_jsonb(m) end) returning id into did;
if k='add' then insert into public.members(cs,"char",name,rank,sec,cid,wings,managers,commander) values(n->>'cs',n->>'char',coalesce(n->>'name',''),n->>'rank',coalesce(n->>'sec',''),coalesce(n->>'cid',''),coalesce(n->>'wings',''),coalesce(n->>'managers',''),coalesce((n->>'commander')::boolean,false)) returning * into z;
perform private.note(did,w,'توظيف','الرتبة: '||z.rank,'decision',z.rank,rs,byn,app);
elsif k='fire' then delete from public.members where cs=t; perform private.note(did,w,'فصل',m.rank,'warn','فصل',rs,byn,app);
elsif k='action' then x:=n->>'type'; y:='-';
if x is null or x not in('إنذار عادي','إنذار متوسط','إجازة','عودة من الإجازة','إيقاف عن العمل','عودة من الإيقاف') then raise exception 'bad action'; end if;
if x like 'إنذار%' then p:=case when x='إنذار عادي' then array['خصم 10 نقاط','خصم 15 نقطة','خصم 20 نقطة','إيقاف أسبوع','إيقاف أسبوعين','فصل'] when m.rank like '%Cadet%' then array['خصم 15 نقطة','حرمان من الترقية أسبوعين','فصل'] else array['خصم 35 نقطة','خصم 45 نقطة','إيقاف أسبوع + سحب وينق','حرمان من الترقيات أسبوعين','تنزيل رتبة','فصل'] end;
select count(*)+1 into c from public.log g where g.type=x and right(g.who,length(m."char")+3)=' · '||m."char"; y:='Strike '||c||' · '||p[least(c,array_length(p,1))]; end if;
perform private.note(did,w,x,y,case when x like 'إنذار%' or x='إيقاف عن العمل' then 'warn' end,case when x like 'إنذار%' then 'Police Warn '||c||' ('||x||' · '||p[least(c,array_length(p,1))]||')' else x end,rs,byn,app);
elsif k='edit' then
update public.members set cs=n->>'cs',"char"=n->>'char',name=coalesce(n->>'name',''),rank=n->>'rank',sec=coalesce(n->>'sec',''),cid=coalesce(n->>'cid',''),wings=coalesce(n->>'wings',''),managers=coalesce(n->>'managers',''),commander=coalesce((n->>'commander')::boolean,false),rank_at=case when m.rank<>n->>'rank' and l>1 then now() else rank_at end where cs=t returning * into z;
if m.rank<>z.rank then if (select sort from public.ranks where name=z.rank)<(select sort from public.ranks where name=m.rank) then perform private.note(did,w,'ترقية','من '||m.rank||' إلى '||z.rank,'decision',z.rank,rs,byn,app); else perform private.note(did,w,'تنزيل رتبة','من '||m.rank||' إلى '||z.rank,'warn','تنزيل رتبة إلى '||z.rank,rs,byn,app); end if; end if;
select string_agg(v,'، ') into x from unnest(string_to_array(nullif(z.wings,''),',')) v where not v=any(coalesce(string_to_array(nullif(m.wings,''),','),'{}')); if x is not null then perform private.note(did,w,'منح وينق',x,'decision',x||' Wing',rs,byn,app); end if;
select string_agg(v,'، ') into x from unnest(string_to_array(nullif(m.wings,''),',')) v where not v=any(coalesce(string_to_array(nullif(z.wings,''),','),'{}')); if x is not null then perform private.note(did,w,'سحب وينق',x,'warn','سحب وينق: '||x,rs,byn,app); end if;
select string_agg(v,'، ') into x from (select unnest(string_to_array(nullif(z.managers,''),',')) v union all select 'Wing Commander' where z.commander and not m.commander union all select z.sec where z.sec<>m.sec and z.sec not in('','-')) q where not v=any(coalesce(string_to_array(nullif(m.managers,''),','),'{}')); if x is not null then perform private.note(did,w,'تعيين مسؤولية',x,'decision',x,rs,byn,app); end if;
select string_agg(v,'، ') into x from (select unnest(string_to_array(nullif(m.managers,''),',')) v union all select 'Wing Commander' where m.commander and not z.commander union all select m.sec where z.sec in('','-') and m.sec not in('','-')) q where not v=any(coalesce(string_to_array(nullif(z.managers,''),','),'{}')); if x is not null then perform private.note(did,w,'سحب مسؤولية',x,'warn','سحب مسؤولية: '||x,rs,byn,app); end if;
if m.cs<>z.cs then perform private.note(did,w,'تغيير كول ساين','من '||m.cs||' إلى '||z.cs,null,null,rs,byn,app); end if;
else raise exception 'bad kind'; end if;
if z.cs is not null then update public.decisions set after=to_jsonb(z) where id=did; end if; end$$;
create or replace function private.do_propose(k text,t text,n jsonb) returns text language plpgsql security definer set search_path='' as $$
declare l int:=private.lvl(); m public.members; j boolean; me text:=private.whoami(); begin
if l>3 then raise exception 'denied'; end if;
if k not in('add','edit','fire','action') or n is null or length(n::text)>4000 then raise exception 'bad kind'; end if;
if k<>'add' then select * into m from public.members where cs=t for update; if not found then raise exception 'stale'; end if; end if;
j:=coalesce(private.is_major(k,m,n),true);
if l=1 or (l=2 and not j) then perform private.apply(k,t,n,me,'',l); return 'done'; end if;
if (select count(*) from public.requests where by_user=auth.uid() and state='pending')>=50 then raise exception 'too many'; end if;
insert into public.requests(by_user,by_name,kind,target,old,new,major) values(auth.uid(),me,k,t,case when k<>'add' then to_jsonb(m) end,n,j); return case when j then 'major' else 'minor' end; end$$;
create or replace function private.do_decide(rid bigint,ok boolean) returns text language plpgsql security definer set search_path='' as $$
declare l int:=private.lvl(); q public.requests; m public.members; me text:=private.whoami(); j boolean; begin
if l>3 then raise exception 'denied'; end if;
select * into q from public.requests where id=rid and state='pending' for update; if not found then raise exception 'stale'; end if;
if not ok and q.by_user=auth.uid() then update public.requests set state='rejected',decided_by=me,decided_at=now() where id=rid; return 'cancelled'; end if;
if q.kind<>'add' then select * into m from public.members where cs=q.target for update; end if;
j:=q.major or (ok and coalesce(private.is_major(q.kind,m,q.new),true));
if l>2 or (l=2 and j) or (l>1 and q.by_user=auth.uid()) then raise exception 'denied'; end if;
if ok then if q.kind<>'add' and (m.cs is null or to_jsonb(m)-'status'-'rank_at'<>q.old-'status'-'rank_at') then raise exception 'stale'; end if;
perform private.apply(q.kind,q.target,q.new,q.by_name,me,l); end if;
update public.requests set state=case when ok then 'approved' else 'rejected' end,decided_by=me,decided_at=now() where id=rid; return 'done'; end$$;
create function private.do_undo(did bigint) returns text language plpgsql security definer set search_path='' as $$
declare l int:=private.lvl(); d public.decisions; m public.members; begin
select * into d from public.decisions where id=did and undone_at is null for update; if not found then raise exception 'gone'; end if;
if not (l=1 or (l=2 and d.exec=auth.uid())) then raise exception 'denied'; end if;
if d.kind in('add','edit') then select * into m from public.members where cs=d.after->>'cs' for update;
if m.cs is null or to_jsonb(m)-'status'-'rank_at'<>d.after-'status'-'rank_at' then raise exception 'stale'; end if;
delete from public.members where cs=m.cs; end if;
if d.kind in('edit','fire') then insert into public.members select * from jsonb_populate_record(null::public.members,d.old); end if;
delete from public.log where dec_id=did;
update public.decisions set undone_by=private.whoami(),undone_at=now() where id=did;
update private.messages set want_delete=true where dec_id=did; perform private.do_sync(); return 'done'; end$$;
create function private.do_webhook(room text,u text) returns text language plpgsql security definer set search_path='' as $$begin
if not private.is_staff(true) then raise exception 'denied'; end if;
if room not in('warn','decision') then raise exception 'bad room'; end if;
if u='' then delete from private.settings where key=room;
elsif u='test' then perform private.post(room,null,case room when 'warn' then E'> **Officer :** U-00 | Test\n> **Warning :** رسالة تجربة\n> **Reason :** التأكد من الربط\n> **Issued By :** Internal Affairs (I.A)' else E'> **Officer :** U-00 | Test\n> **Rank :** رسالة تجربة\n> **Reason :** التأكد من الربط\n> **Issued By :** Internal Affairs (I.A)' end);
elsif u is not null then if u !~ '^https://((ptb|canary)\.)?discord(app)?\.com/api/webhooks/[0-9]+/[A-Za-z0-9_-]+$' then raise exception 'bad url'; end if;
insert into private.settings values(room,u) on conflict(key) do update set value=excluded.value; end if;
return case when exists(select 1 from private.settings where key=room) then 'on' else 'off' end; end$$;
create function public.undo(did bigint) returns text language sql set search_path='' as $$select private.do_undo(did)$$;
create function public.sync_discord() returns void language sql set search_path='' as $$select private.do_sync()$$;
create function public.webhook(room text,u text default null) returns text language sql set search_path='' as $$select private.do_webhook(room,u)$$;
revoke all on function private.post(text,bigint,text),private.do_sync(),private.note(bigint,text,text,text,text,text,text,text,text),private.apply(text,text,jsonb,text,text,int),private.do_undo(bigint),private.do_webhook(text,text),public.undo(bigint),public.sync_discord(),public.webhook(text,text) from public,anon,authenticated;
grant execute on function private.do_sync(),private.do_undo(bigint),private.do_webhook(text,text),public.undo(bigint),public.sync_discord(),public.webhook(text,text) to authenticated;
commit;
select 'تم بنجاح' as result,(select count(*) from net._http_response) as net_ok,(select count(*) from pg_proc where proname='http_delete') as del_ok;
