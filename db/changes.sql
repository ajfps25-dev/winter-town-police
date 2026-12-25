begin;
create table public.role_changes(id text primary key check(id ~ '^[0-9]{15,22}$'),at timestamptz not null,actor_id text,actor text not null default '',target_id text not null,target text not null default '',mid uuid,added jsonb not null default '[]',removed jsonb not null default '[]',reason text,state text not null default 'open' check(state in('open','reverting','reverted','approved','closed')),job bigint,note text,by_name text,done_at timestamptz);
create index role_changes_open on public.role_changes(state,at);
alter table public.role_changes enable row level security;
revoke all on public.role_changes from anon,authenticated;
grant select,insert,update,delete on public.role_changes to service_role;
grant select on public.role_changes to authenticated;
create policy r on public.role_changes for select to authenticated using((select private.is_staff()));
create function private.rc_ok(a jsonb,r jsonb,m public.members) returns boolean language sql immutable set search_path='' as $$
select not exists(select 1 from jsonb_array_elements(a) x where not (x->'names' ?| private.names(m)) and not (m.cs is null and x->'names' ? 'Fired From Police')) and not exists(select 1 from jsonb_array_elements(r) x where x->'names' ?| private.names(m))$$;
create function private.on_change_in() returns trigger language plpgsql security definer set search_path='' as $$
declare m public.members; begin
if exists(select 1 from public.role_changes where id=new.id) then return null; end if;
select mid into new.mid from public.discord_links where discord_id=new.target_id;
if new.mid is not null then select * into m from public.members where mid=new.mid; if private.rc_ok(new.added,new.removed,m) then return null; end if; end if; return new; end$$;
create trigger on_change_in before insert on public.role_changes for each row execute function private.on_change_in();
create function private.on_change_fixed() returns trigger language plpgsql security definer set search_path='' as $$
declare z public.members; g uuid; begin
if not(tg_op='INSERT' and new.kind='fire' or tg_op='UPDATE' and old.after is null and new.after is not null) then return null; end if;
g:=coalesce(new.after->>'mid',new.old->>'mid')::uuid; if new.after is not null then z:=jsonb_populate_record(null::public.members,new.after); end if;
update public.role_changes c set state='approved',by_name=private.whoami(),done_at=now(),note='اعتُمد بقرار رسمي' where c.mid=g and c.state='open' and private.rc_ok(c.added,c.removed,z); return null; end$$;
create trigger on_change_fixed after insert or update on public.decisions for each row execute function private.on_change_fixed();
create function private.on_revert_job() returns trigger language plpgsql security definer set search_path='' as $$begin
if new.state in('done','failed') and new.state<>old.state and new.data ? 'rc' then
update public.role_changes set state=case when new.state='done' and new.applied is not null then 'reverted' else 'open' end,done_at=case when new.state='done' and new.applied is not null then now() end where id=new.data->>'rc' and job=new.id and state='reverting'; end if; return null; end$$;
create trigger on_revert_job after update on public.bot_jobs for each row execute function private.on_revert_job();
create function private.do_settle(cid text,how text,why text) returns text language plpgsql security definer set search_path='' as $$
declare c public.role_changes; m public.members; me text:=private.whoami(); p text[]; q text[]; j bigint; w text; begin
if private.lvl()>2 then raise exception 'denied'; end if;
if how not in('revert','close') then raise exception 'bad kind'; end if;
if coalesce(btrim(why),'')='' then raise exception 'reason'; end if;
select * into c from public.role_changes where id=cid for update; if not found or c.state not in('open','reverting') or (how='revert' and c.state<>'open') then raise exception 'gone'; end if;
if c.mid is not null then select * into m from public.members where mid=c.mid; end if;
w:=left(coalesce(m.cs||' · '||m."char",c.target),60);
if how='revert' then
if not exists(select 1 from public.bot_config where key='roles' and value='1') then raise exception 'roles off'; end if;
select coalesce(array_agg(x->'names'->>0),'{}') into p from jsonb_array_elements(c.removed) x; select coalesce(array_agg(x->'names'->>0),'{}') into q from jsonb_array_elements(c.added) x;
insert into public.bot_jobs(kind,mid,data,add_names,remove_names) values('roles',c.mid,jsonb_build_object('who',w,'keep',to_jsonb(private.names(m)),'did',c.target_id,'rc',c.id),p,q) returning id into j; end if;
update public.role_changes set state=case how when 'revert' then 'reverting' else 'closed' end,job=j,note=left(why,300),by_name=me,done_at=case how when 'close' then now() end where id=cid;
insert into public.log(who,type,note,exec) values(w,case how when 'revert' then 'إرجاع رتبة ديسكورد' else 'إغلاق تغيير ديسكورد' end,left('غيّرها: '||c.actor||' | السبب: '||why,240)||' — بقرار: '||me,auth.uid());
return 'done'; end$$;
create function public.settle(cid text,how text,why text) returns text language sql set search_path='' as $$select private.do_settle(cid,how,why)$$;
revoke all on function private.rc_ok(jsonb,jsonb,public.members),private.on_change_in(),private.on_change_fixed(),private.on_revert_job(),private.do_settle(text,text,text),public.settle(text,text,text) from public,anon,authenticated;
grant execute on function private.do_settle(text,text,text),public.settle(text,text,text) to authenticated;
commit;
select 'تم بنجاح' as result;
