begin;
create extension if not exists pg_net;
create table if not exists private.settings(key text primary key,value text not null);
revoke all on private.settings from public,anon,authenticated;
create or replace function private.send_discord(kind text,person text,body text) returns void language plpgsql security definer set search_path='' as $$
declare u text; d text; b text; a text; f jsonb; begin
select value into u from private.settings where key='webhook'; if u is null then return; end if;
d:=split_part(body,' — بقرار: ',1); b:=split_part(body,' — بقرار: ',2); a:=split_part(b,' · اعتماد: ',2); b:=split_part(b,' · اعتماد: ',1);
f:=jsonb_build_array(jsonb_build_object('name','العسكري','value',coalesce(nullif(person,''),'-'),'inline',true));
if d not in('','-') then f:=f||jsonb_build_object('name','التفاصيل','value',left(d,900),'inline',false); end if;
if b<>'' then f:=f||jsonb_build_object('name','صاحب القرار','value',b,'inline',true); end if;
if a<>'' then f:=f||jsonb_build_object('name','اعتماد','value',a,'inline',true); end if;
perform net.http_post(url:=u,body:=jsonb_build_object('username','Winter Town Police','allowed_mentions',jsonb_build_object('parse','[]'::jsonb),'embeds',jsonb_build_array(jsonb_build_object('title','قرار إداري | '||kind,'color',case when kind in('ترقية','منح وينق','انضمام') then 3066993 when kind in('فصل','تنزيل رتبة') then 15158332 when kind like 'إنذار%' or kind in('سحب وينق','إيقاف عن العمل') then 15105570 else 3447003 end,'fields',f,'thumbnail',jsonb_build_object('url','https://ajfps25-dev.github.io/winter-town-police/img/logo.jpg'),'footer',jsonb_build_object('text','الشؤون العسكرية · Winter Town Police'),'timestamp',to_char(now() at time zone 'utc','YYYY-MM-DD"T"HH24:MI:SS"Z"')))),headers:='{"Content-Type":"application/json"}'::jsonb);
end$$;
create or replace function private.log_to_discord() returns trigger language plpgsql security definer set search_path='' as $$begin
begin if new.type<>'تغيير كول ساين' then perform private.send_discord(new.type,new.who,new.note); end if; exception when others then null; end; return null; end$$;
drop trigger if exists to_discord on public.log;
create trigger to_discord after insert on public.log for each row execute function private.log_to_discord();
create or replace function private.do_webhook(u text) returns text language plpgsql security definer set search_path='' as $$begin
if not private.is_staff(true) then raise exception 'denied'; end if;
if u is null then return case when exists(select 1 from private.settings where key='webhook') then 'on' else 'off' end; end if;
if u='' then delete from private.settings where key='webhook'; return 'off'; end if;
if u='test' then perform private.send_discord('رسالة تجربة','-','الربط شغال'); return 'on'; end if;
if u !~ '^https://((ptb|canary)\.)?discord(app)?\.com/api/webhooks/[0-9]+/[A-Za-z0-9_-]+$' then raise exception 'bad url'; end if;
insert into private.settings values('webhook',u) on conflict(key) do update set value=excluded.value; return 'on'; end$$;
create or replace function public.webhook(u text default null) returns text language sql set search_path='' as $$select private.do_webhook(u)$$;
revoke all on function private.send_discord(text,text,text),private.log_to_discord(),private.do_webhook(text),public.webhook(text) from public,anon,authenticated;
grant execute on function private.do_webhook(text),public.webhook(text) to authenticated;
commit;
select 'تم بنجاح' as result;
