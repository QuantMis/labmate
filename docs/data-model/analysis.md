# Analysis (Data & Output)

This is what a [Lab](./labs.md) actually produces. The primary act is **capturing
readings**; **analysis** (evaluating the formulas) is a separate activity that can happen
live *or* later. Everything here is owned by a **group**, scoped to a lab.

```mermaid
erDiagram
  lab_groups ||--o{ readings : records
  lab_measurements ||--o{ readings : "typed by"
  lab_groups ||--o{ analyses : runs
  analyses ||--o{ analysis_results : produces
  lab_calculations ||--o{ analysis_results : "typed by"
  lab_groups ||--o| lab_reports : "writes up"
```

## `readings`

A single recorded value: one measurement, one trial, for one group.

| Column | Type | Notes |
| ------ | ---- | ----- |
| `id` | `uuid` PK | |
| `lab_id` | `uuid` | FK → `labs(id)` `ON DELETE CASCADE`. Denormalized for RLS/queries. |
| `group_id` | `uuid` | FK → `lab_groups(id)` `ON DELETE CASCADE`. The owner. |
| `lab_measurement_id` | `uuid` | FK → `lab_measurements(id)`. What's being measured. |
| `trial_no` | `int` default `1` | 1…`lab_measurements.trials`. |
| `value_num` | `numeric` null | Used when the measurement's `data_type` is numeric. |
| `value_text` | `text` null | Used for `text` measurements. |
| `value_bool` | `boolean` null | Used for `boolean` measurements. |
| `recorded_by` | `uuid` | FK → `profiles(id)`. Which member entered it. |
| `recorded_at` | `timestamptz` default `now()` | |
| `note` | `text` null | Optional remark on the reading. |

`UNIQUE (group_id, lab_measurement_id, trial_no)` — one value per cell; re-entry updates.

> **Value storage (implementation note).** Typed columns (`value_num` / `value_text` /
> `value_bool`) rather than JSONB keep analysis math and CSV export trivial and let the
> DB validate ranges. The active column is chosen by the measurement's `data_type`.

## `analyses`

One analysis pass for a group — the act of computing the calculations over the group's
readings. Live computation and a deferred "analysis session" are the same row; only the
timing differs.

| Column | Type | Notes |
| ------ | ---- | ----- |
| `id` | `uuid` PK | |
| `lab_id` | `uuid` | FK → `labs(id)` `ON DELETE CASCADE`. |
| `group_id` | `uuid` | FK → `lab_groups(id)` `ON DELETE CASCADE`. |
| `status` | `analysis_status` enum default `draft` | `draft` / `complete`. |
| `performed_by` | `uuid` null | FK → `profiles(id)`. |
| `started_at` | `timestamptz` default `now()` | |
| `completed_at` | `timestamptz` null | |

`UNIQUE (lab_id, group_id)` — one current analysis per group. (If we later want history,
drop the constraint and add a `revision` column; flagged, not built.)

## `analysis_results`

The computed value for one calculation within an analysis.

| Column | Type | Notes |
| ------ | ---- | ----- |
| `id` | `uuid` PK | |
| `analysis_id` | `uuid` | FK → `analyses(id)` `ON DELETE CASCADE`. |
| `lab_calculation_id` | `uuid` | FK → `lab_calculations(id)`. Which formula. |
| `value_num` | `numeric` null | The computed result. |
| `within_tolerance` | `boolean` null | vs `expected_value`/`tolerance`, when defined. |
| `error_pct` | `numeric` null | Percent deviation from `expected_value`, when defined. |
| `computed_at` | `timestamptz` default `now()` | |

`UNIQUE (analysis_id, lab_calculation_id)` — one result per calculation per pass.

> **Where computation runs.** The expression engine (see
> [experiments.md › formula engine](./experiments.md#calculation_defs)) evaluates
> `lab_calculations.expression` over the group's `readings`. Results are **persisted**
> here (not recomputed on every read) so reports and exports are stable and a closed lab
> stays reproducible. `per_trial` calculations may produce a value per trial that the
> engine aggregates; the stored `value_num` is the headline figure.

## `lab_reports`

The end deliverable: a group's write-up and conclusion.

| Column | Type | Notes |
| ------ | ---- | ----- |
| `id` | `uuid` PK | |
| `lab_id` | `uuid` | FK → `labs(id)` `ON DELETE CASCADE`. |
| `group_id` | `uuid` | FK → `lab_groups(id)` `ON DELETE CASCADE`. |
| `title` | `text` | |
| `body` | `text` null | Rich (markdown). Method, observations, discussion. |
| `conclusion` | `text` null | |
| `status` | `report_status` enum default `draft` | `draft` / `submitted`. |
| `created_by` | `uuid` | FK → `profiles(id)`. |
| `submitted_at` | `timestamptz` null | |
| `created_at` | `timestamptz` default `now()` | |
| `updated_at` | `timestamptz` | |

`UNIQUE (lab_id, group_id)` — one report per group.

## Export (not a table)

Data export is an **app feature derived from the rows above**, not stored state. A lab's
data exports as CSV / charts from:

- `readings` → a tidy table: `group, measurement (symbol/unit), trial_no, value`.
- `analysis_results` → `group, calculation (symbol/unit), value, expected, within_tolerance, error_pct`.

Charts (e.g. scatter of measured vs. trial, results vs. expected) render client-side from
the same data. This matters most for the **PhD/research** audience. No schema needed.

## `attachments` (optional, future)

For report figures, photos of apparatus/setup, or rich manual media stored in **Supabase
Storage**:

| Column | Type | Notes |
| ------ | ---- | ----- |
| `id` | `uuid` PK | |
| `owner_type` | `text` | `report` / `reading` / `step` / `lab`. |
| `owner_id` | `uuid` | The referenced row. |
| `storage_path` | `text` | Path in a Storage bucket. |
| `kind` | `text` | `image` / `file` / `chart`. |
| `uploaded_by` | `uuid` | FK → `profiles(id)`. |
| `created_at` | `timestamptz` default `now()` | |

Flagged as future; not required for the first cut.

## RLS

All data here is **group-scoped**. Define a helper, e.g.
`is_group_member(group_id)` and `is_lab_host(lab_id)`, and reuse across policies.

| Table | SELECT | INSERT / UPDATE / DELETE |
| ----- | ------ | ------------------------ |
| `readings` | group members **or** lab host | group members (host read-only) |
| `analyses` | group members **or** lab host | group members |
| `analysis_results` | group members **or** lab host | group members (often written by the engine on behalf of a member) |
| `lab_reports` | group members **or** lab host | group members; once `submitted`, author edits lock while the host retains read |

The host can read every group's data in their lab (to monitor and review); a group can
never see another group's data.

## Related

- What's being measured/computed comes from → [labs.md › frozen content](./labs.md#frozen-content-snapshot-copies)
- Formula semantics → [experiments.md › calculation_defs](./experiments.md#calculation_defs)
