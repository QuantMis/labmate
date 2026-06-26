-- LabMate — Row Level Security
-- Enable RLS on every table, then define policies. Multiple permissive
-- policies are OR'd; the helper fns from the functions migration keep
-- cross-table checks recursion-free.

alter table profiles            enable row level security;
alter table experiments         enable row level security;
alter table measurement_defs    enable row level security;
alter table calculation_defs    enable row level security;
alter table experiment_steps    enable row level security;
alter table apparatus           enable row level security;
alter table experiment_apparatus enable row level security;
alter table labs                enable row level security;
alter table lab_measurements    enable row level security;
alter table lab_calculations    enable row level security;
alter table lab_apparatus       enable row level security;
alter table lab_groups          enable row level security;
alter table lab_participants    enable row level security;
alter table readings            enable row level security;
alter table analyses            enable row level security;
alter table analysis_results    enable row level security;
alter table lab_reports         enable row level security;

-- ────────────────────────────  profiles  ──────────────────────────────
-- World-readable (we show authors/hosts/members by name). Self-edit only.
-- INSERT is handled by the handle_new_user trigger (definer), not clients.
create policy profiles_select_all on profiles
  for select using (true);
create policy profiles_update_own on profiles
  for update using (id = auth.uid()) with check (id = auth.uid());

-- ──────────────────────────  experiments  ─────────────────────────────
create policy experiments_select on experiments
  for select using (visibility = 'public' or created_by = auth.uid());
create policy experiments_insert on experiments
  for insert with check (created_by = auth.uid());
create policy experiments_update on experiments
  for update using (created_by = auth.uid()) with check (created_by = auth.uid());
create policy experiments_delete on experiments
  for delete using (created_by = auth.uid());

-- Experiment children: readable if the parent is visible; writable if owned.
create policy measurement_defs_select on measurement_defs
  for select using (can_read_experiment(experiment_id));
create policy measurement_defs_write on measurement_defs
  for all using (owns_experiment(experiment_id)) with check (owns_experiment(experiment_id));

create policy calculation_defs_select on calculation_defs
  for select using (can_read_experiment(experiment_id));
create policy calculation_defs_write on calculation_defs
  for all using (owns_experiment(experiment_id)) with check (owns_experiment(experiment_id));

create policy experiment_steps_select on experiment_steps
  for select using (can_read_experiment(experiment_id));
create policy experiment_steps_write on experiment_steps
  for all using (owns_experiment(experiment_id)) with check (owns_experiment(experiment_id));

create policy experiment_apparatus_select on experiment_apparatus
  for select using (can_read_experiment(experiment_id));
create policy experiment_apparatus_write on experiment_apparatus
  for all using (owns_experiment(experiment_id)) with check (owns_experiment(experiment_id));

-- ───────────────────────────  apparatus  ──────────────────────────────
create policy apparatus_select on apparatus
  for select using (is_public or created_by = auth.uid());
create policy apparatus_write on apparatus
  for all using (created_by = auth.uid()) with check (created_by = auth.uid());

-- ─────────────────────────────  labs  ─────────────────────────────────
-- Code-based discovery goes through join_lab (definer), so no public read.
create policy labs_select on labs
  for select using (host_id = auth.uid() or is_lab_participant(id));
create policy labs_insert on labs
  for insert with check (host_id = auth.uid());
create policy labs_update on labs
  for update using (host_id = auth.uid()) with check (host_id = auth.uid());
create policy labs_delete on labs
  for delete using (host_id = auth.uid());

-- Frozen lab content + groups: any participant reads; host writes.
create policy lab_measurements_select on lab_measurements
  for select using (is_lab_host(lab_id) or is_lab_participant(lab_id));
create policy lab_measurements_write on lab_measurements
  for all using (is_lab_host(lab_id)) with check (is_lab_host(lab_id));

create policy lab_calculations_select on lab_calculations
  for select using (is_lab_host(lab_id) or is_lab_participant(lab_id));
create policy lab_calculations_write on lab_calculations
  for all using (is_lab_host(lab_id)) with check (is_lab_host(lab_id));

create policy lab_apparatus_select on lab_apparatus
  for select using (is_lab_host(lab_id) or is_lab_participant(lab_id));
create policy lab_apparatus_write on lab_apparatus
  for all using (is_lab_host(lab_id)) with check (is_lab_host(lab_id));

create policy lab_groups_select on lab_groups
  for select using (is_lab_host(lab_id) or is_lab_participant(lab_id));
create policy lab_groups_write on lab_groups
  for all using (is_lab_host(lab_id)) with check (is_lab_host(lab_id));

-- Participants: host manages all rows; a participant may read co-participants.
-- There is deliberately NO blanket self-update policy: it would let a student
-- change their own role (privilege escalation) or hop into another group
-- (IDOR). Self-service changes go through the column-whitelisted definer fns
-- set_my_participant_status / set_my_group. Joining is via join_lab (definer).
create policy lab_participants_select on lab_participants
  for select using (is_lab_host(lab_id) or is_lab_participant(lab_id));
create policy lab_participants_host_write on lab_participants
  for all using (is_lab_host(lab_id)) with check (is_lab_host(lab_id));

-- ───────────────────────  data (group-scoped)  ────────────────────────
create policy readings_select on readings
  for select using (is_lab_host(lab_id) or is_group_member(group_id));
create policy readings_write on readings
  for all using (is_group_member(group_id)) with check (is_group_member(group_id));

create policy analyses_select on analyses
  for select using (is_lab_host(lab_id) or is_group_member(group_id));
create policy analyses_write on analyses
  for all using (is_group_member(group_id)) with check (is_group_member(group_id));

create policy analysis_results_select on analysis_results
  for select using (
    is_lab_host(analysis_lab(analysis_id)) or is_group_member(analysis_group(analysis_id))
  );
create policy analysis_results_write on analysis_results
  for all using (is_group_member(analysis_group(analysis_id)))
  with check (is_group_member(analysis_group(analysis_id)));

-- Reports: group members write; once submitted, edits/deletes lock (host
-- keeps read access via the select policy).
create policy lab_reports_select on lab_reports
  for select using (is_lab_host(lab_id) or is_group_member(group_id));
create policy lab_reports_insert on lab_reports
  for insert with check (is_group_member(group_id));
create policy lab_reports_update on lab_reports
  for update using (is_group_member(group_id) and status = 'draft')
  with check (is_group_member(group_id));
create policy lab_reports_delete on lab_reports
  for delete using (is_group_member(group_id) and status = 'draft');
