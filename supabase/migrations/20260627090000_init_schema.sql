-- LabMate — initial schema
-- Enums, tables, constraints, indexes, and the updated_at trigger.
-- See docs/data-model/ for the design rationale behind every table.

-- ───────────────────────────── extensions ─────────────────────────────
create extension if not exists pgcrypto; -- gen_random_uuid()

-- ───────────────────────────────  enums  ──────────────────────────────
create type visibility         as enum ('private', 'unlisted', 'public');
create type difficulty         as enum ('beginner', 'intermediate', 'advanced');
create type step_type          as enum ('instruction', 'safety', 'checkpoint', 'measure');
create type data_type          as enum ('number', 'integer', 'text', 'boolean');
create type tolerance_type     as enum ('absolute', 'percent');
create type lab_kind           as enum ('class', 'solo');
create type lab_pace           as enum ('live', 'async');
create type lab_status         as enum ('draft', 'ready', 'lobby', 'running', 'analysis', 'closed');
create type participant_role   as enum ('host', 'ta', 'student');
create type participant_status as enum ('invited', 'joined', 'active', 'left');
create type analysis_status    as enum ('draft', 'complete');
create type report_status      as enum ('draft', 'submitted');

-- ──────────────────────── updated_at trigger fn ───────────────────────
create or replace function set_updated_at()
returns trigger language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

-- ════════════════════════════  IDENTITY  ══════════════════════════════

create table profiles (
  id            uuid primary key references auth.users(id) on delete cascade,
  display_name  text not null default 'Guest',
  avatar_url    text,
  bio           text,
  is_guest      boolean not null default false,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);
create trigger profiles_set_updated_at
  before update on profiles
  for each row execute function set_updated_at();

-- ════════════════════════════  AUTHORING  ═════════════════════════════

create table experiments (
  id               uuid primary key default gen_random_uuid(),
  title            text not null,
  slug             text,
  discipline       text,
  summary          text,
  description      text,
  difficulty       difficulty,
  est_duration_min int check (est_duration_min is null or est_duration_min > 0),
  cover_image_url  text,
  visibility       visibility not null default 'private',
  forked_from      uuid references experiments(id) on delete set null,
  version          int not null default 1,
  created_by       uuid not null references profiles(id) on delete cascade,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  published_at     timestamptz
);
create index experiments_created_by_idx on experiments(created_by);
create index experiments_visibility_idx on experiments(visibility);
create index experiments_forked_from_idx on experiments(forked_from);
create trigger experiments_set_updated_at
  before update on experiments
  for each row execute function set_updated_at();

create table measurement_defs (
  id            uuid primary key default gen_random_uuid(),
  experiment_id uuid not null references experiments(id) on delete cascade,
  position      int not null default 0,
  name          text not null,
  symbol        text not null,
  unit          text,
  data_type     data_type not null default 'number',
  trials        int not null default 1 check (trials >= 1),
  min           numeric,
  max           numeric,
  notes         text,
  unique (experiment_id, symbol)
);
create index measurement_defs_experiment_idx on measurement_defs(experiment_id);

create table calculation_defs (
  id             uuid primary key default gen_random_uuid(),
  experiment_id  uuid not null references experiments(id) on delete cascade,
  position       int not null default 0,
  name           text not null,
  symbol         text not null,
  unit           text,
  expression     text not null,
  per_trial      boolean not null default false,
  expected_value numeric,
  tolerance      numeric check (tolerance is null or tolerance >= 0),
  tolerance_type tolerance_type not null default 'percent',
  notes          text,
  unique (experiment_id, symbol)
);
create index calculation_defs_experiment_idx on calculation_defs(experiment_id);

create table experiment_steps (
  id                 uuid primary key default gen_random_uuid(),
  experiment_id      uuid not null references experiments(id) on delete cascade,
  position           int not null,
  type               step_type not null default 'instruction',
  title              text,
  body               text not null default '',
  media              jsonb,
  measurement_def_id uuid references measurement_defs(id) on delete set null,
  created_at         timestamptz not null default now(),
  unique (experiment_id, position)
);
create index experiment_steps_experiment_idx on experiment_steps(experiment_id);

create table apparatus (
  id          uuid primary key default gen_random_uuid(),
  name        text not null,
  category    text,
  description text,
  image_url   text,
  is_public   boolean not null default true,
  created_by  uuid not null references profiles(id) on delete cascade,
  created_at  timestamptz not null default now()
);
create index apparatus_created_by_idx on apparatus(created_by);

create table experiment_apparatus (
  id            uuid primary key default gen_random_uuid(),
  experiment_id uuid not null references experiments(id) on delete cascade,
  apparatus_id  uuid references apparatus(id) on delete set null,
  ad_hoc_name   text,
  quantity      numeric not null default 1 check (quantity > 0),
  unit          text,
  is_required   boolean not null default true,
  notes         text,
  position      int not null default 0,
  check (apparatus_id is not null or ad_hoc_name is not null)
);
create index experiment_apparatus_experiment_idx on experiment_apparatus(experiment_id);

-- ════════════════════════════  INSTANCES  ═════════════════════════════

create table labs (
  id                 uuid primary key default gen_random_uuid(),
  experiment_id      uuid references experiments(id) on delete set null,
  experiment_version int,
  host_id            uuid not null references profiles(id) on delete cascade,
  title              text not null,
  kind               lab_kind not null,
  pace               lab_pace not null,
  status             lab_status not null default 'draft',
  join_code          text,
  allow_guests       boolean not null default true,
  manual_snapshot    jsonb not null default '[]'::jsonb,
  scheduled_at       timestamptz,
  opens_at           timestamptz,
  closes_at          timestamptz,
  location           text,
  created_at         timestamptz not null default now(),
  published_at       timestamptz,
  started_at         timestamptz,
  ended_at           timestamptz
);
create index labs_host_idx on labs(host_id);
create index labs_experiment_idx on labs(experiment_id);
-- A join_code is unique only among labs that are currently joinable.
create unique index labs_join_code_active_idx
  on labs(join_code)
  where join_code is not null and status in ('lobby', 'running', 'analysis');

create table lab_measurements (
  id                        uuid primary key default gen_random_uuid(),
  lab_id                    uuid not null references labs(id) on delete cascade,
  source_measurement_def_id uuid,
  position                  int not null default 0,
  name                      text not null,
  symbol                    text not null,
  unit                      text,
  data_type                 data_type not null default 'number',
  trials                    int not null default 1 check (trials >= 1),
  min                       numeric,
  max                       numeric,
  notes                     text,
  unique (lab_id, symbol)
);
create index lab_measurements_lab_idx on lab_measurements(lab_id);

create table lab_calculations (
  id                        uuid primary key default gen_random_uuid(),
  lab_id                    uuid not null references labs(id) on delete cascade,
  source_calculation_def_id uuid,
  position                  int not null default 0,
  name                      text not null,
  symbol                    text not null,
  unit                      text,
  expression                text not null,
  per_trial                 boolean not null default false,
  expected_value            numeric,
  tolerance                 numeric,
  tolerance_type            tolerance_type not null default 'percent',
  notes                     text,
  unique (lab_id, symbol)
);
create index lab_calculations_lab_idx on lab_calculations(lab_id);

create table lab_apparatus (
  id           uuid primary key default gen_random_uuid(),
  lab_id       uuid not null references labs(id) on delete cascade,
  apparatus_id uuid references apparatus(id) on delete set null,
  ad_hoc_name  text,
  quantity     numeric not null default 1 check (quantity > 0),
  unit         text,
  is_required  boolean not null default true,
  notes        text,
  position     int not null default 0,
  check (apparatus_id is not null or ad_hoc_name is not null)
);
create index lab_apparatus_lab_idx on lab_apparatus(lab_id);

create table lab_groups (
  id         uuid primary key default gen_random_uuid(),
  lab_id     uuid not null references labs(id) on delete cascade,
  name       text not null,
  position   int not null default 0,
  created_at timestamptz not null default now()
);
create index lab_groups_lab_idx on lab_groups(lab_id);

create table lab_participants (
  id         uuid primary key default gen_random_uuid(),
  lab_id     uuid not null references labs(id) on delete cascade,
  profile_id uuid not null references profiles(id) on delete cascade,
  role       participant_role not null default 'student',
  group_id   uuid references lab_groups(id) on delete set null,
  status     participant_status not null default 'joined',
  joined_at  timestamptz not null default now(),
  unique (lab_id, profile_id)
);
create index lab_participants_lab_idx on lab_participants(lab_id);
create index lab_participants_profile_idx on lab_participants(profile_id);
create index lab_participants_group_idx on lab_participants(group_id);

-- ══════════════════════════  DATA & OUTPUT  ═══════════════════════════

create table readings (
  id                 uuid primary key default gen_random_uuid(),
  lab_id             uuid not null references labs(id) on delete cascade,
  group_id           uuid not null references lab_groups(id) on delete cascade,
  lab_measurement_id uuid not null references lab_measurements(id) on delete cascade,
  trial_no           int not null default 1 check (trial_no >= 1),
  value_num          numeric,
  value_text         text,
  value_bool         boolean,
  recorded_by        uuid references profiles(id) on delete set null,
  recorded_at        timestamptz not null default now(),
  note               text,
  unique (group_id, lab_measurement_id, trial_no)
);
create index readings_lab_idx on readings(lab_id);
create index readings_group_idx on readings(group_id);
create index readings_measurement_idx on readings(lab_measurement_id);

create table analyses (
  id           uuid primary key default gen_random_uuid(),
  lab_id       uuid not null references labs(id) on delete cascade,
  group_id     uuid not null references lab_groups(id) on delete cascade,
  status       analysis_status not null default 'draft',
  performed_by uuid references profiles(id) on delete set null,
  started_at   timestamptz not null default now(),
  completed_at timestamptz,
  unique (lab_id, group_id)
);
create index analyses_lab_idx on analyses(lab_id);
create index analyses_group_idx on analyses(group_id);

create table analysis_results (
  id                 uuid primary key default gen_random_uuid(),
  analysis_id        uuid not null references analyses(id) on delete cascade,
  lab_calculation_id uuid not null references lab_calculations(id) on delete cascade,
  value_num          numeric,
  within_tolerance   boolean,
  error_pct          numeric,
  computed_at        timestamptz not null default now(),
  unique (analysis_id, lab_calculation_id)
);
create index analysis_results_analysis_idx on analysis_results(analysis_id);

create table lab_reports (
  id           uuid primary key default gen_random_uuid(),
  lab_id       uuid not null references labs(id) on delete cascade,
  group_id     uuid not null references lab_groups(id) on delete cascade,
  title        text not null default '',
  body         text,
  conclusion   text,
  status       report_status not null default 'draft',
  created_by   uuid references profiles(id) on delete set null,
  submitted_at timestamptz,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  unique (lab_id, group_id)
);
create index lab_reports_lab_idx on lab_reports(lab_id);
create trigger lab_reports_set_updated_at
  before update on lab_reports
  for each row execute function set_updated_at();
