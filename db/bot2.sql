begin;
create or replace function private.names(m public.members) returns text[] language sql immutable set search_path='' as $$select case when m.cs is null then '{}'::text[] else array_remove(array_remove(array['LSPD',m.rank,nullif(m.sec,''),case when m.commander then 'Wing Commander' end]||coalesce(string_to_array(nullif(m.wings,''),','),'{}')||coalesce(string_to_array(nullif(m.managers,''),','),'{}'),null),'-') end$$;
create or replace function private.roles_job(did bigint,m public.members,z public.members,extra text[]) returns void language plpgsql security definer set search_path='' as $$
declare a text[]:=private.names(m); b text[]:=private.names(z); p text[]; q text[]; begin
if not private.bot_on() then return; end if;
select coalesce(array_agg(v),'{}') into p from unnest(b||coalesce(extra,'{}')) v where not v=any(a);
select coalesce(array_agg(v),'{}') into q from unnest(a) v where not v=any(b);
if z.cs is null then p:=p||array['Fired From Police']; elsif m.cs is null then q:=q||array['Fired From Police']; end if;
if p='{}' and q='{}' then return; end if;
insert into public.bot_jobs(dec_id,kind,mid,data,add_names,remove_names) values(did,'roles',coalesce(z.mid,m.mid),jsonb_build_object('who',coalesce(z.cs,m.cs)||' | '||coalesce(z."char",m."char"),'keep',to_jsonb(b)),p,q); end$$;
revoke all on function private.names(public.members),private.roles_job(bigint,public.members,public.members,text[]) from public,anon,authenticated;
commit;
select 'تم بنجاح' as result;
