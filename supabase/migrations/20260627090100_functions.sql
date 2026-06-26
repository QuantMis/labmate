-- LabMate — functions
-- 1. profile provisioning trigger
-- 2. SECURITY DEFINER access helpers (reused by RLS policies; definer = no recursion)
-- 3. business operations: fork_experiment, publish_lab, join_lab

-- ─────────────────── 1. profile provisioning ──────────────────────────
-- Keep public.profiles in lockstep with auth.users. Runs as definer so it
-- bypasses RLS on profiles.
create or replace function handle_new_user()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  insert into public.profiles (id, display_name, is_guest)
  values (
    new.id,
    coalesce(
      nullif(new.raw_user_meta_data ->> 'display_name', ''),
      case when coalesce(new.is_anonymous, false)
           then 'Guest'
           else nullif(split_part(coalesce(new.email, ''), '@', 1), '')
      end,
      'Guest'
    ),
    coalesce(new.is_anonymous, false)
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function handle_new_user();

-- ─────────────────── 2. access helpers ────────────────────────────────
-- All SECURITY DEFINER + STABLE: they read membership tables with RLS
-- bypassed, so policies can call them without recursive policy evaluation.

create or replace function is_lab_host(_lab_id uuid)
returns boolean language sql security definer stable set search_path = public as $$
  select exists (select 1 from labs where id = _lab_id and host_id = auth.uid());
$$;

create or replace function is_lab_participant(_lab_id uuid)
returns boolean language sql security definer stable set search_path = public as $$
  select exists (
    select 1 from lab_participants
    where lab_id = _lab_id and profile_id = auth.uid()
  );
$$;

create or replace function is_group_member(_group_id uuid)
returns boolean language sql security definer stable set search_path = public as $$
  select exists (
    select 1 from lab_participants
    where group_id = _group_id and profile_id = auth.uid()
  );
$$;

create or replace function can_read_experiment(_experiment_id uuid)
returns boolean language sql security definer stable set search_path = public as $$
  select exists (
    select 1 from experiments
    where id = _experiment_id
      and (visibility = 'public' or created_by = auth.uid())
  );
$$;

create or replace function owns_experiment(_experiment_id uuid)
returns boolean language sql security definer stable set search_path = public as $$
  select exists (
    select 1 from experiments where id = _experiment_id and created_by = auth.uid()
  );
$$;

-- analysis_results is gated through its parent analysis.
create or replace function analysis_group(_analysis_id uuid)
returns uuid language sql security definer stable set search_path = public as $$
  select group_id from analyses where id = _analysis_id;
$$;

create or replace function analysis_lab(_analysis_id uuid)
returns uuid language sql security definer stable set search_path = public as $$
  select lab_id from analyses where id = _analysis_id;
$$;

-- ─────────────────── 3. business operations ───────────────────────────

-- Deep-copy an experiment (and all child rows) into a new one owned by the
-- caller. Returns the new experiment id. Step→measurement bindings are
-- remapped by symbol (symbols are unique per experiment).
create or replace function fork_experiment(_source uuid)
returns uuid
language plpgsql security definer set search_path = public
as $$
declare
  _uid uuid := auth.uid();
  _new uuid;
begin
  if _uid is null then raise exception 'must be authenticated'; end if;
  if not can_read_experiment(_source) then
    raise exception 'experiment not found or not visible';
  end if;

  insert into experiments (
    title, slug, discipline, summary, description, difficulty,
    est_duration_min, cover_image_url, visibility, forked_from, version, created_by
  )
  select title, slug, discipline, summary, description, difficulty,
         est_duration_min, cover_image_url, 'private', id, 1, _uid
  from experiments where id = _source
  returning id into _new;

  insert into measurement_defs (experiment_id, position, name, symbol, unit, data_type, trials, min, max, notes)
  select _new, position, name, symbol, unit, data_type, trials, min, max, notes
  from measurement_defs where experiment_id = _source;

  insert into calculation_defs (experiment_id, position, name, symbol, unit, expression, per_trial, expected_value, tolerance, tolerance_type, notes)
  select _new, position, name, symbol, unit, expression, per_trial, expected_value, tolerance, tolerance_type, notes
  from calculation_defs where experiment_id = _source;

  insert into experiment_steps (experiment_id, position, type, title, body, media, measurement_def_id)
  select _new, s.position, s.type, s.title, s.body, s.media, nm.id
  from experiment_steps s
  left join measurement_defs om on om.id = s.measurement_def_id
  left join measurement_defs nm on nm.experiment_id = _new and nm.symbol = om.symbol
  where s.experiment_id = _source;

  insert into experiment_apparatus (experiment_id, apparatus_id, ad_hoc_name, quantity, unit, is_required, notes, position)
  select _new, apparatus_id, ad_hoc_name, quantity, unit, is_required, notes, position
  from experiment_apparatus where experiment_id = _source;

  return _new;
end;
$$;

-- Snapshot an experiment into a frozen, runnable lab owned by the caller.
-- Copies the manual into manual_snapshot and the defs into lab-owned tables.
-- For solo labs, sets up a group of one and starts the lab immediately.
create or replace function publish_lab(
  _experiment    uuid,
  _kind          lab_kind    default 'class',
  _pace          lab_pace    default 'live',
  _title         text        default null,
  _allow_guests  boolean     default true,
  _scheduled_at  timestamptz default null,
  _location      text        default null
)
returns uuid
language plpgsql security definer set search_path = public
as $$
declare
  _uid uuid := auth.uid();
  _lab uuid;
  _grp uuid;
begin
  if _uid is null then raise exception 'must be authenticated'; end if;
  if not can_read_experiment(_experiment) then
    raise exception 'experiment not found or not visible';
  end if;

  insert into labs (
    experiment_id, experiment_version, host_id, title, kind, pace, status,
    allow_guests, manual_snapshot, scheduled_at, location, published_at
  )
  select
    e.id, e.version, _uid, coalesce(_title, e.title), _kind, _pace, 'ready',
    _allow_guests,
    coalesce((
      select jsonb_agg(
               jsonb_build_object(
                 'position', s.position,
                 'type',     s.type,
                 'title',    s.title,
                 'body',     s.body,
                 'media',    s.media,
                 'symbol',   m.symbol      -- bound measurement, if any
               ) order by s.position)
      from experiment_steps s
      left join measurement_defs m on m.id = s.measurement_def_id
      where s.experiment_id = e.id
    ), '[]'::jsonb),
    _scheduled_at, _location, now()
  from experiments e
  where e.id = _experiment
  returning id into _lab;

  insert into lab_measurements (lab_id, source_measurement_def_id, position, name, symbol, unit, data_type, trials, min, max, notes)
  select _lab, id, position, name, symbol, unit, data_type, trials, min, max, notes
  from measurement_defs where experiment_id = _experiment;

  insert into lab_calculations (lab_id, source_calculation_def_id, position, name, symbol, unit, expression, per_trial, expected_value, tolerance, tolerance_type, notes)
  select _lab, id, position, name, symbol, unit, expression, per_trial, expected_value, tolerance, tolerance_type, notes
  from calculation_defs where experiment_id = _experiment;

  insert into lab_apparatus (lab_id, apparatus_id, ad_hoc_name, quantity, unit, is_required, notes, position)
  select _lab, apparatus_id, ad_hoc_name, quantity, unit, is_required, notes, position
  from experiment_apparatus where experiment_id = _experiment;

  -- the host is always a participant
  insert into lab_participants (lab_id, profile_id, role)
  values (_lab, _uid, 'host');

  if _kind = 'solo' then
    insert into lab_groups (lab_id, name, position)
    values (_lab, 'Solo', 0)
    returning id into _grp;

    update lab_participants
      set group_id = _grp, role = 'student'
      where lab_id = _lab and profile_id = _uid;

    update labs set status = 'running', started_at = now() where id = _lab;
  end if;

  return _lab;
end;
$$;

-- Join a lab by its code (definer, so we don't expose a public read on labs).
-- Optionally sets the joiner's display name (handy for guests). Idempotent.
create or replace function join_lab(_join_code text, _nickname text default null)
returns uuid
language plpgsql security definer set search_path = public
as $$
declare
  _uid uuid := auth.uid();
  _lab labs%rowtype;
begin
  if _uid is null then raise exception 'must be authenticated'; end if;

  select * into _lab
  from labs
  where join_code = _join_code
    and status in ('lobby', 'running', 'analysis')
  limit 1;

  if _lab.id is null then
    raise exception 'lab not found or not open for joining';
  end if;

  -- Guest status is taken from the signed JWT (authoritative), with the
  -- profiles column only as a fallback: users can edit their own profile, so
  -- the is_guest column alone must not gate access.
  if not _lab.allow_guests
     and (
       coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false)
       or exists (select 1 from profiles where id = _uid and is_guest)
     ) then
    raise exception 'this lab requires an account';
  end if;

  insert into lab_participants (lab_id, profile_id, role, status)
  values (_lab.id, _uid, 'student', 'joined')
  on conflict (lab_id, profile_id) do update set status = 'joined';

  if _nickname is not null and length(trim(_nickname)) > 0 then
    update profiles set display_name = _nickname where id = _uid;
  end if;

  return _lab.id;
end;
$$;

-- Constrained self-service updates to one's OWN participant row. These exist
-- instead of a blanket self-update RLS policy, which would let a participant
-- change their own role (privilege escalation) or hop into another group
-- (IDOR — group membership gates all recorded data). Each whitelists exactly
-- the columns that may change; role and lab_id can only be changed by the host.

create or replace function set_my_participant_status(_lab_id uuid, _status participant_status)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'must be authenticated'; end if;
  if _status not in ('joined', 'active', 'left') then
    raise exception 'status % is not self-settable', _status;
  end if;
  update lab_participants
    set status = _status
    where lab_id = _lab_id and profile_id = auth.uid();
  if not found then raise exception 'not a participant of this lab'; end if;
end;
$$;

create or replace function set_my_group(_lab_id uuid, _group_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'must be authenticated'; end if;
  -- may only join a group that belongs to this same lab (null = leave group)
  if _group_id is not null and not exists (
       select 1 from lab_groups where id = _group_id and lab_id = _lab_id) then
    raise exception 'group does not belong to this lab';
  end if;
  update lab_participants
    set group_id = _group_id
    where lab_id = _lab_id and profile_id = auth.uid();
  if not found then raise exception 'not a participant of this lab'; end if;
end;
$$;

-- ─────────────────── grants ───────────────────────────────────────────
-- Helpers are evaluated inside RLS policies for any role.
grant execute on function is_lab_host(uuid)         to authenticated, anon;
grant execute on function is_lab_participant(uuid)  to authenticated, anon;
grant execute on function is_group_member(uuid)     to authenticated, anon;
grant execute on function can_read_experiment(uuid) to authenticated, anon;
grant execute on function owns_experiment(uuid)     to authenticated, anon;
grant execute on function analysis_group(uuid)      to authenticated, anon;
grant execute on function analysis_lab(uuid)        to authenticated, anon;

-- Business ops require an authenticated session (guests count as authenticated).
grant execute on function fork_experiment(uuid) to authenticated;
grant execute on function publish_lab(uuid, lab_kind, lab_pace, text, boolean, timestamptz, text) to authenticated;
grant execute on function join_lab(text, text) to authenticated;
grant execute on function set_my_participant_status(uuid, participant_status) to authenticated;
grant execute on function set_my_group(uuid, uuid) to authenticated;
