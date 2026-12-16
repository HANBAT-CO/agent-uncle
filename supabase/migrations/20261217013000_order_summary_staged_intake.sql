begin;
create table order_summary_jobs.uploads (
  id uuid primary key default gen_random_uuid(),
  owner uuid not null references auth.users(id) on delete cascade,
  scope text not null,
  client_key uuid not null,
  digest text not null,
  sources text[] not null,
  sizes int[] not null,
  file_counts int[] not null,
  started_at timestamptz not null default statement_timestamp(),
  expires_at timestamptz not null default statement_timestamp() + interval '10 minutes',
  published_job uuid unique references order_summary_jobs.jobs(id) on delete cascade,
  unique(owner,scope,client_key)
);
create index on order_summary_jobs.uploads(expires_at) where published_job is null;
create table order_summary_jobs.upload_chunks (
  upload_id uuid not null references order_summary_jobs.uploads(id) on delete cascade,
  grp int not null,
  seq int not null,
  payload text not null,
  primary key(upload_id,grp,seq)
);
alter table order_summary_jobs.uploads enable row level security;
alter table order_summary_jobs.upload_chunks enable row level security;
revoke all on order_summary_jobs.uploads, order_summary_jobs.upload_chunks
  from public, anon, authenticated, service_role;

-- Stage outside the worker queue; no jobs/parts visible until publication.
create function public.order_summary_job_begin_upload_v1(
  actor uuid, client_key uuid, payload_digest text, sources text[], sizes int[], file_counts int[]
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  active_scope text := order_summary_jobs.scope_for(actor);
  intake order_summary_jobs.uploads%rowtype;
  existing order_summary_jobs.jobs%rowtype;
begin
  if actor is null or not exists(select 1 from auth.users where id=actor)
    then return jsonb_build_object('error','auth'); end if;
  if client_key is null or coalesce(payload_digest !~ '^[0-9a-f]{64}$', true)
    or coalesce(cardinality(sizes),0) not between 1 and 5
    or cardinality(file_counts) is distinct from cardinality(sizes)
    or coalesce(cardinality(sources),0) not between 1 and 20
    or exists(select 1 from unnest(sizes) x where x is null or x not between 2 and 28062028)
    or exists(select 1 from unnest(file_counts) x where x is null or x not between 1 and 4)
    or exists(select 1 from unnest(sources) x where x is null or x !~ '^[a-zA-Z0-9_-]{1,64}$')
    or (select count(distinct x) from unnest(sources) x) <> cardinality(sources)
    or (select sum(x) from unnest(sizes) x) > 28062028
    or (select sum(x) from unnest(file_counts) x) <> cardinality(sources)
    then return jsonb_build_object('error','input'); end if;
  perform pg_advisory_xact_lock(hashtextextended('order-summary-user:' || actor::text,0));
  select * into existing from order_summary_jobs.jobs j
    where j.owner=actor and j.scope=active_scope and j.client_key=order_summary_job_begin_upload_v1.client_key;
  if found then
    if existing.digest <> payload_digest then return jsonb_build_object('error','conflict'); end if;
    if existing.expires_at <= statement_timestamp() then return jsonb_build_object('error','not_found'); end if;
    return jsonb_build_object('snapshot',order_summary_jobs.snapshot(existing.id));
  end if;
  delete from order_summary_jobs.uploads u where u.owner=actor and u.published_job is null
    and u.expires_at <= statement_timestamp();
  select * into intake from order_summary_jobs.uploads u where u.owner=actor and u.scope=active_scope
    and u.client_key=order_summary_job_begin_upload_v1.client_key;
  if found then
    if intake.digest <> payload_digest or intake.sources <> sources
      or intake.sizes <> sizes or intake.file_counts <> file_counts
      then return jsonb_build_object('error','conflict'); end if;
  else
    -- A newly opened client has no in-memory key. Once the prior HTTP window
    -- has expired, a new key in the same scope may replace an unpublished stage.
    delete from order_summary_jobs.uploads u where u.owner=actor and u.scope=active_scope
      and u.published_job is null and u.started_at < statement_timestamp()-interval '45 seconds';
    if exists(select 1 from order_summary_jobs.uploads u where u.owner=actor and u.published_job is null)
      or exists(select 1 from order_summary_jobs.jobs j join order_summary_jobs.parts p on p.job=j.id
        where j.owner=actor and j.expires_at>statement_timestamp() and p.state in ('queued','running'))
      or (select count(*) from order_summary_jobs.jobs j where j.owner=actor
        and j.created_at>statement_timestamp()-interval '1 hour') >= 5
      then return jsonb_build_object('error','busy'); end if;
    insert into order_summary_jobs.uploads(owner,scope,client_key,digest,sources,sizes,file_counts)
      values(actor,active_scope,client_key,payload_digest,sources,sizes,file_counts) returning * into intake;
  end if;
  return jsonb_build_object('upload_id',intake.id,'uploaded',coalesce((
    select jsonb_agg(jsonb_build_array(c.grp,c.seq)) from order_summary_jobs.upload_chunks c
     where c.upload_id=intake.id), '[]'::jsonb));
end $$;

create function public.order_summary_job_put_chunk_v1(actor uuid, upload uuid, grp int, seq int, chunk text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  intake order_summary_jobs.uploads%rowtype;
  existing text;
  fragment_limit constant int := 524288;
  expected int;
begin
  select * into intake from order_summary_jobs.uploads u where u.id=upload and u.owner=actor
    and u.scope=order_summary_jobs.scope_for(actor) and u.expires_at>statement_timestamp() for update;
  if not found then return jsonb_build_object('error','not_found'); end if;
  if grp is null or grp not between 1 and cardinality(intake.sizes)
    or seq is null or seq not between 1 and ((intake.sizes[grp]+fragment_limit-1)/fragment_limit)
    then return jsonb_build_object('error','input'); end if;
  expected := least(fragment_limit,intake.sizes[grp]-(seq-1)*fragment_limit);
  if chunk is null or octet_length(chunk) <> expected
    then return jsonb_build_object('error','input'); end if;
  if intake.published_job is not null then return jsonb_build_object('saved',true); end if;
  select c.payload into existing from order_summary_jobs.upload_chunks c
    where c.upload_id=upload and c.grp=order_summary_job_put_chunk_v1.grp and c.seq=order_summary_job_put_chunk_v1.seq;
  if found then
    if existing <> chunk then return jsonb_build_object('error','conflict'); end if;
    return jsonb_build_object('saved',true);
  end if;
  insert into order_summary_jobs.upload_chunks(upload_id,grp,seq,payload) values(upload,grp,seq,chunk);
  return jsonb_build_object('saved',true);
end $$;

create function public.order_summary_job_publish_upload_v1(actor uuid, upload uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  active_scope text := order_summary_jobs.scope_for(actor);
  intake order_summary_jobs.uploads%rowtype;
  existing order_summary_jobs.jobs%rowtype;
  jid uuid;
begin
  if actor is null then return jsonb_build_object('error','auth'); end if;
  perform pg_advisory_xact_lock(hashtextextended('order-summary-user:' || actor::text,0));
  select * into intake from order_summary_jobs.uploads u where u.id=upload and u.owner=actor
    and u.scope=active_scope and (u.published_job is not null or u.expires_at>statement_timestamp()) for update;
  if not found then return jsonb_build_object('error','not_found'); end if;
  select * into existing from order_summary_jobs.jobs j where j.owner=actor and j.scope=active_scope
    and j.client_key=intake.client_key;
  if found then
    if existing.digest <> intake.digest then return jsonb_build_object('error','conflict'); end if;
    if existing.expires_at <= statement_timestamp() then return jsonb_build_object('error','not_found'); end if;
    return order_summary_jobs.snapshot(existing.id);
  end if;
  if (select count(*) from order_summary_jobs.upload_chunks c where c.upload_id=upload)
    <> (select sum((x+524287)/524288) from unnest(intake.sizes) x)
    then return jsonb_build_object('error','incomplete'); end if;
  if exists(select 1 from order_summary_jobs.jobs j join order_summary_jobs.parts p on p.job=j.id
      where j.owner=actor and j.expires_at>statement_timestamp() and p.state in ('queued','running'))
    or (select count(*) from order_summary_jobs.jobs j where j.owner=actor
        and j.created_at>statement_timestamp()-interval '1 hour') >= 5
    then return jsonb_build_object('error','busy'); end if;
  insert into order_summary_jobs.jobs(owner,scope,client_key,digest,source_ids)
    values(actor,active_scope,intake.client_key,intake.digest,intake.sources) returning id into jid;
  insert into order_summary_jobs.parts(job,ordinal,file_count,packet)
    select jid,i,intake.file_counts[i],jsonb_build_object('staged',true,'fragments',(intake.sizes[i]+524287)/524288)
    from generate_series(1,cardinality(intake.sizes)) i;
  update order_summary_jobs.uploads u set published_job=jid where u.id=upload;
  return order_summary_jobs.snapshot(jid);
end $$;

-- A worker holding the current lease gets only a single bounded fragment.
create function public.order_summary_job_read_chunk_v1(job_id uuid, seq int, lease_id uuid, fragment int)
returns text language sql stable security definer set search_path = '' as $$
  select c.payload from order_summary_jobs.upload_chunks c
    join order_summary_jobs.uploads u on u.id=c.upload_id
    join order_summary_jobs.jobs j on j.id=u.published_job
    join order_summary_jobs.parts p on p.job=j.id and p.ordinal=c.grp
    where c.seq=$4 and p.ordinal=$2 and p.job=$1 and p.lease=$3
     and p.state='running' and p.lease_until>statement_timestamp() and j.expires_at>statement_timestamp()
     and j.scope=order_summary_jobs.scope_for(j.owner)
$$;

create function order_summary_jobs.remove_saved_chunks() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  delete from order_summary_jobs.upload_chunks c using order_summary_jobs.uploads u
    where c.upload_id=u.id and c.grp=new.ordinal and u.published_job=new.job;
  return new;
end $$;
revoke all on function order_summary_jobs.remove_saved_chunks() from public;
create trigger order_summary_saved_chunks after update of state on order_summary_jobs.parts
  for each row when (new.state='complete' and old.state is distinct from new.state)
  execute function order_summary_jobs.remove_saved_chunks();

create function public.order_summary_job_cleanup_uploads_v1() returns boolean
language sql security definer set search_path = '' as $$
  with removed as (
    delete from order_summary_jobs.uploads u where u.id in (
      select x.id from order_summary_jobs.uploads x where x.published_job is null
        and x.expires_at<=statement_timestamp() order by x.expires_at limit 2 for update skip locked
    ) returning id
  )
  select count(*)>=0 from removed
$$;

revoke all on function public.order_summary_job_begin_upload_v1(uuid,uuid,text,text[],int[],int[]),
  public.order_summary_job_put_chunk_v1(uuid,uuid,int,int,text), public.order_summary_job_publish_upload_v1(uuid,uuid),
  public.order_summary_job_read_chunk_v1(uuid,int,uuid,int), public.order_summary_job_cleanup_uploads_v1()
  from public, anon, authenticated;
grant execute on function public.order_summary_job_begin_upload_v1(uuid,uuid,text,text[],int[],int[]),
  public.order_summary_job_put_chunk_v1(uuid,uuid,int,int,text), public.order_summary_job_publish_upload_v1(uuid,uuid),
  public.order_summary_job_read_chunk_v1(uuid,int,uuid,int), public.order_summary_job_cleanup_uploads_v1()
  to service_role;
commit;
