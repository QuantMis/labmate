# Labs (Instances)

A **Lab** is one *frozen, runnable instance* of an [Experiment](./experiments.md). When a
host "publishes a Lab," the experiment's content is **snapshot-copied** into lab-owned
tables so the instance is self-contained: later edits to the source experiment never
change a live or past lab, and recorded data keeps stable foreign keys.

A single `labs` entity covers all three audiences via two flags:

| Flag | Values | Meaning |
| ---- | ------ | ------- |
| `kind` | `class` / `solo` | Multi-participant hosted lab vs. one person (PhD student / hobbyist). |
| `pace` | `live` / `async` | Real-time coordinated vs. open self-paced window. |

A solo run is simply `kind = solo` with one group containing one member. The data layer
([analysis.md](./analysis.md)) is identical across every combination.

```mermaid
erDiagram
  experiments ||--o{ labs : "instantiated as"
  labs ||--o{ lab_measurements : frozen
  labs ||--o{ lab_calculations : frozen
  labs ||--o{ lab_apparatus : frozen
  labs ||--o{ lab_groups : has
  labs ||--o{ lab_participants : has
  profiles ||--o{ lab_participants : joins
  lab_groups ||--o{ lab_participants : contains
```

## `labs`

| Column | Type | Notes |
| ------ | ---- | ----- |
| `id` | `uuid` PK | |
| `experiment_id` | `uuid` null | FK → `experiments(id)` `ON DELETE SET NULL`. Provenance only. |
| `experiment_version` | `int` null | Source `experiments.version` captured at publish time. |
| `host_id` | `uuid` | FK → `profiles(id)`. The owner/host. |
| `title` | `text` | Defaults from the experiment; host may override. |
| `kind` | `lab_kind` enum | `class` / `solo`. |
| `pace` | `lab_pace` enum | `live` / `async`. |
| `status` | `lab_status` enum default `draft` | `draft` → `ready` → `lobby` → `running` → `analysis` → `closed`. |
| `join_code` | `text` null | Short code for class labs. Unique among active labs. |
| `allow_guests` | `boolean` default `true` | Whether anonymous sign-in may join (see [profiles › guests](./profiles.md#guests)). |
| `manual_snapshot` | `jsonb` | Frozen copy of `experiment_steps` (ordered array). |
| `scheduled_at` | `timestamptz` null | When the lab is meant to run. |
| `opens_at` / `closes_at` | `timestamptz` null | Window for `async` labs. |
| `location` | `text` null | Room/venue, free text. |
| `created_at` | `timestamptz` default `now()` | |
| `published_at` | `timestamptz` null | When snapshotted to `ready`. |
| `started_at` / `ended_at` | `timestamptz` null | Run boundaries. |

### Why `manual_snapshot` is JSONB but measurements/calculations are tables

The manual (steps) is **rendered**, never referenced by other rows, so it rides along as
JSON. Measurements and calculations are **pointed at** by `readings` and
`analysis_results`, so they need real rows with stable IDs — hence the tables below.

## Frozen content (snapshot copies)

### `lab_measurements`

Frozen copy of the experiment's [`measurement_defs`](./experiments.md#measurement_defs).
`readings` reference these.

| Column | Type | Notes |
| ------ | ---- | ----- |
| `id` | `uuid` PK | |
| `lab_id` | `uuid` | FK → `labs(id)` `ON DELETE CASCADE`. |
| `source_measurement_def_id` | `uuid` null | Provenance (no FK enforcement; source may change/vanish). |
| `position` | `int` | |
| `name` / `symbol` / `unit` | `text` | `symbol` unique per lab. |
| `data_type` | `data_type` enum | |
| `trials` | `int` | |
| `min` / `max` | `numeric` null | |
| `notes` | `text` null | |

### `lab_calculations`

Frozen copy of [`calculation_defs`](./experiments.md#calculation_defs).
`analysis_results` reference these.

| Column | Type | Notes |
| ------ | ---- | ----- |
| `id` | `uuid` PK | |
| `lab_id` | `uuid` | FK → `labs(id)` `ON DELETE CASCADE`. |
| `source_calculation_def_id` | `uuid` null | Provenance. |
| `position` | `int` | |
| `name` / `symbol` / `unit` | `text` | `symbol` unique per lab. |
| `expression` | `text` | |
| `per_trial` | `boolean` | |
| `expected_value` | `numeric` null | |
| `tolerance` | `numeric` null | |
| `tolerance_type` | `tolerance_type` enum | |
| `notes` | `text` null | |

### `lab_apparatus`

Frozen, inventory-matched apparatus list for this lab.

| Column | Type | Notes |
| ------ | ---- | ----- |
| `id` | `uuid` PK | |
| `lab_id` | `uuid` | FK → `labs(id)` `ON DELETE CASCADE`. |
| `apparatus_id` | `uuid` null | FK → `apparatus(id)` (catalog ref, provenance). |
| `ad_hoc_name` | `text` null | …or a one-off item. |
| `quantity` | `numeric` | |
| `unit` | `text` null | |
| `is_required` | `boolean` | |
| `notes` | `text` null | |
| `position` | `int` | |

## Participants & groups

### `lab_groups`

A bench/team that **owns the data it records**. Solo labs auto-create one group.

| Column | Type | Notes |
| ------ | ---- | ----- |
| `id` | `uuid` PK | |
| `lab_id` | `uuid` | FK → `labs(id)` `ON DELETE CASCADE`. |
| `name` | `text` | e.g. "Bench 1". |
| `position` | `int` | |
| `created_at` | `timestamptz` default `now()` | |

### `lab_participants`

Who is in a lab and in what role. `group_id` is null while a participant is in the lobby
(joined but not yet assigned to a bench).

| Column | Type | Notes |
| ------ | ---- | ----- |
| `id` | `uuid` PK | |
| `lab_id` | `uuid` | FK → `labs(id)` `ON DELETE CASCADE`. |
| `profile_id` | `uuid` | FK → `profiles(id)`. May be an anonymous (guest) profile. |
| `role` | `participant_role` enum | `host` / `ta` / `student`. |
| `group_id` | `uuid` null | FK → `lab_groups(id)`. Null = unassigned/lobby. |
| `status` | `participant_status` enum default `joined` | `invited` / `joined` / `active` / `left`. |
| `joined_at` | `timestamptz` default `now()` | |

`UNIQUE (lab_id, profile_id)` — one membership per person per lab.

## Publishing a Lab (the snapshot)

Publishing is a single server-side function, e.g. `publish_lab(experiment_id, opts)`,
running as one transaction:

```text
1. INSERT labs (experiment_id, experiment_version = experiments.version, host = auth.uid(),
                kind, pace, allow_guests, title, schedule…), status = 'ready'
2. manual_snapshot  ← ordered JSON of experiment_steps
3. INSERT lab_measurements   ← copy of measurement_defs
4. INSERT lab_calculations   ← copy of calculation_defs
5. INSERT lab_apparatus      ← copy of experiment_apparatus
6. if kind = 'solo': create one lab_group + one lab_participant (host as student)
```

After step 6 the lab is **fully self-contained**; the source experiment may be edited or
even deleted without affecting it.

## Lifecycle & status

```text
draft ──publish──▶ ready ──open──▶ lobby ──start──▶ running ──▶ analysis ──▶ closed
                     │                                  ▲            │
   (async labs may skip lobby and open a window between opens_at/closes_at)
```

- **Class + live**: host opens (`lobby`) and shares `join_code`; participants join
  (account or guest) → assigned to groups → `running`; **groups self-pace** while the
  host monitors live progress; → `analysis` → `closed`.
- **Class + async**: opens a window (`opens_at`/`closes_at`); groups work independently.
- **Solo**: one group/participant; typically `async`; the person captures and analyzes
  at their own pace.

> **Live coordination is monitoring, not lockstep.** Each group advances the manual and
> records readings independently; the host sees presence/progress. Realtime is delivered
> via Supabase Realtime subscriptions on `lab_participants` / `readings`, not by the host
> stepping everyone forward together.

## Joining a lab

Joining is a `SECURITY DEFINER` function, e.g. `join_lab(join_code, nickname)`:

```text
1. resolve lab by join_code (must be in lobby/running and accepting joins)
2. if session is anonymous and lab.allow_guests = false → reject
3. UPSERT lab_participants (lab_id, profile_id = auth.uid(), role = 'student')
```

This avoids exposing a broad public read on `labs` just to look up a code.

## RLS

| Table | SELECT | Writes |
| ----- | ------ | ------ |
| `labs` | host, or any current `lab_participants` member; code-based discovery via `join_lab` | host only |
| `lab_measurements`, `lab_calculations`, `lab_apparatus`, `lab_groups` | any participant of the parent lab | host only |
| `lab_participants` | host, or co-participants of the same lab | host manages all rows. A participant changes only their **own** `status`/`group` via the column-whitelisted `set_my_participant_status` / `set_my_group` RPCs — there is **no blanket self-update policy** (it would allow role escalation / group-hopping). `set_my_group` only accepts a group in the same lab. Joining is via `join_lab`. |

## Related

- Where this content comes from → [experiments.md](./experiments.md)
- What groups produce → [analysis.md](./analysis.md)
- Guests & join identity → [profiles.md](./profiles.md#guests)
