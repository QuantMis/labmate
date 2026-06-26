# LabMate — Data Model

This folder documents the LabMate data model, grouped by domain. Start here for the
big picture and cross-cutting conventions, then dive into a domain file.

| Domain | File | What it covers |
| ------ | ---- | -------------- |
| Identity | [profiles.md](./profiles.md) | Users, guests (anonymous auth), how accounts work |
| Authoring | [experiments.md](./experiments.md) | The reusable **Experiment** template, manual, measurements, calculations, apparatus catalog, fork/publish |
| Instances | [labs.md](./labs.md) | A **Lab** — a frozen, runnable instance of an experiment; groups, participants, join flow |
| Data & output | [analysis.md](./analysis.md) | Readings, analyses, computed results, reports, export |

## The core idea

LabMate is an **interactive lab environment** (not a school management system). It's
Kahoot-style: there are **no organizations or courses** — anyone can author an
experiment or host a lab, and others join. It serves three audiences with one model:

1. A teacher running a lab for a class
2. A PhD student running an experiment alone
3. A hobbyist running an experiment alone

## Vocabulary

| Term | Meaning |
| ---- | ------- |
| **Experiment** | The reusable, authored *template* — the manual, what to measure, the formulas, recommended apparatus. Public, forkable, publishable. |
| **Lab** | One *frozen instance* of an experiment that people actually run. Class or solo; live or self-paced. |
| **Group** | A bench/team inside a lab that owns the data it records. Solo runs use a group of one. |
| **Fork** | Copy someone's experiment into your own editable version (lineage kept via `forked_from`). |

## Two layers: author once, run many

```
EXPERIMENT  (editable template)                LAB  (frozen instance)
  experiment_steps                               manual_snapshot (jsonb)
  measurement_defs          ── publish a lab ──▶ lab_measurements   ◀─ readings
  calculation_defs            (snapshot-copy)    lab_calculations   ◀─ analysis_results
  experiment_apparatus                           lab_apparatus
                                                 lab_groups · lab_participants
```

A teacher forks a public experiment, trims the apparatus to match their inventory,
edits the procedure if needed, then **publishes a Lab**. Publishing *snapshot-copies*
the experiment's content into lab-owned tables, so:

- recorded data (`readings`, `analysis_results`) keeps **stable foreign keys**, and
- later edits to the source experiment never alter a past or in-flight lab.

See [labs.md](./labs.md#publishing-a-lab-the-snapshot) for the exact snapshot steps.

## High-level ER overview

```mermaid
erDiagram
  profiles ||--o{ experiments : "authors"
  profiles ||--o{ apparatus : "owns"
  experiments ||--o{ experiment_steps : has
  experiments ||--o{ measurement_defs : has
  experiments ||--o{ calculation_defs : has
  experiments ||--o{ experiment_apparatus : has
  apparatus ||--o{ experiment_apparatus : "referenced by"
  experiments ||--o| experiments : "forked_from"

  experiments ||--o{ labs : "instantiated as"
  labs ||--o{ lab_measurements : "frozen"
  labs ||--o{ lab_calculations : "frozen"
  labs ||--o{ lab_apparatus : "frozen"
  labs ||--o{ lab_groups : has
  labs ||--o{ lab_participants : has
  profiles ||--o{ lab_participants : "joins as"
  lab_groups ||--o{ lab_participants : contains

  lab_groups ||--o{ readings : records
  lab_measurements ||--o{ readings : "typed by"
  lab_groups ||--o{ analyses : runs
  analyses ||--o{ analysis_results : produces
  lab_calculations ||--o{ analysis_results : "typed by"
  lab_groups ||--o| lab_reports : "writes up"
```

## Conventions

- **Postgres / Supabase.** Every table lives in `public`, has **RLS enabled**, and is
  reached through the Supabase client.
- **Primary keys**: `id uuid` default `gen_random_uuid()`. The sole exception is
  `profiles.id`, which equals `auth.users.id`.
- **Timestamps**: `created_at timestamptz default now()`; mutable tables also carry
  `updated_at` maintained by a trigger.
- **Naming**: `snake_case`, plural table names, `*_id` foreign keys.
- **Enums** are Postgres enum types (listed below) rather than free text, except
  open-ended tags like `discipline`.
- **Soft references**: a lab keeps `experiment_id` for provenance with
  `ON DELETE SET NULL` — deleting a source experiment never destroys a lab's data.

### Enum types

| Enum | Values | Used by |
| ---- | ------ | ------- |
| `visibility` | `private`, `unlisted`, `public` | `experiments` |
| `difficulty` | `beginner`, `intermediate`, `advanced` | `experiments` |
| `step_type` | `instruction`, `safety`, `checkpoint`, `measure` | `experiment_steps` |
| `data_type` | `number`, `integer`, `text`, `boolean` | `measurement_defs`, `lab_measurements` |
| `tolerance_type` | `absolute`, `percent` | `calculation_defs`, `lab_calculations` |
| `lab_kind` | `class`, `solo` | `labs` |
| `lab_pace` | `live`, `async` | `labs` |
| `lab_status` | `draft`, `ready`, `lobby`, `running`, `analysis`, `closed` | `labs` |
| `participant_role` | `host`, `ta`, `student` | `lab_participants` |
| `participant_status` | `invited`, `joined`, `active`, `left` | `lab_participants` |
| `analysis_status` | `draft`, `complete` | `analyses` |
| `report_status` | `draft`, `submitted` | `lab_reports` |

## Access-control philosophy (RLS)

- **Experiments & apparatus** are world-readable when `public`; otherwise only the owner.
- **Labs** are managed by their host; **participants** read their own lab's content.
- **Recorded data** (`readings`, `analyses`, `analysis_results`, `lab_reports`) is
  writable only by members of the **owning group**; the host can read every group.
- **Guests** join via Supabase **anonymous sign-in**, so they get a real `auth.uid()`
  and the same RLS rules apply uniformly. See [profiles.md](./profiles.md#guests).

Per-table policies are documented in each domain file.

## Status

Implemented as the initial Supabase migration in [`supabase/migrations/`](../../supabase/migrations/):

- `…_init_schema.sql` — enums, tables, constraints, indexes, `updated_at` trigger
- `…_functions.sql` — `handle_new_user`, RLS access helpers, `fork_experiment`, `publish_lab`, `join_lab`
- `…_policies.sql` — RLS enabled + all policies

The SQL has been validated end-to-end against Postgres 16 (via PGlite): all migrations
apply cleanly and the trigger, the apparatus `CHECK`, `fork_experiment`, and both
`publish_lab` paths behave as designed. It still needs to be **applied to a database** —
`pnpm db:start && pnpm db:reset` locally (Docker), then `pnpm db:types` to generate the
TypeScript types. Open implementation details (formula engine, per-trial vs aggregate
calculations, value storage) are noted inline in the domain files.
