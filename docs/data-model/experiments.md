# Experiments (Authoring)

An **Experiment** is the reusable, authored *template*: the interactive manual, the list
of what to measure, the formulas to compute, and the recommended apparatus. Experiments
are **public and forkable** — a teacher anywhere can take another author's experiment,
customize it to their inventory, run it as a [Lab](./labs.md), and optionally publish
their version back for others.

Nothing here is consumed directly by students at run time — when a Lab is published, this
content is **snapshot-copied** into lab-owned tables (see
[labs.md › snapshot](./labs.md#publishing-a-lab-the-snapshot)). This layer is the
editable source of truth; the Lab is the frozen instance.

```mermaid
erDiagram
  profiles ||--o{ experiments : authors
  experiments ||--o| experiments : forked_from
  experiments ||--o{ experiment_steps : has
  experiments ||--o{ measurement_defs : has
  experiments ||--o{ calculation_defs : has
  experiments ||--o{ experiment_apparatus : has
  apparatus ||--o{ experiment_apparatus : "referenced by"
```

## `experiments`

| Column | Type | Notes |
| ------ | ---- | ----- |
| `id` | `uuid` PK | |
| `title` | `text` | |
| `slug` | `text` null | Optional, for friendly URLs. |
| `discipline` | `text` null | Free tag, e.g. `physics`, `chemistry`, `biology`. |
| `summary` | `text` null | One-liner for cards/search. |
| `description` | `text` null | Rich (markdown). Background, theory, objectives. |
| `difficulty` | `difficulty` enum null | `beginner` / `intermediate` / `advanced`. |
| `est_duration_min` | `int` null | Estimated time to run. |
| `cover_image_url` | `text` null | |
| `visibility` | `visibility` enum default `private` | `private` / `unlisted` / `public`. |
| `forked_from` | `uuid` null | FK → `experiments(id)` `ON DELETE SET NULL`. Lineage. |
| `version` | `int` default `1` | Bumped on meaningful edits; recorded on labs for provenance. |
| `created_by` | `uuid` | FK → `profiles(id)`. The author. |
| `created_at` | `timestamptz` default `now()` | |
| `updated_at` | `timestamptz` | |
| `published_at` | `timestamptz` null | Set when first made `public`. |

## `experiment_steps`

The interactive manual — an ordered list of steps. A step can simply instruct, warn,
gate progress with a checkpoint, or prompt a specific measurement.

| Column | Type | Notes |
| ------ | ---- | ----- |
| `id` | `uuid` PK | |
| `experiment_id` | `uuid` | FK → `experiments(id)` `ON DELETE CASCADE`. |
| `position` | `int` | Order within the manual. Unique per experiment. |
| `type` | `step_type` enum | `instruction` / `safety` / `checkpoint` / `measure`. |
| `title` | `text` null | |
| `body` | `text` | Rich (markdown). |
| `media` | `jsonb` null | Array of `{ kind, url, caption }` (images, video, diagrams). |
| `measurement_def_id` | `uuid` null | FK → `measurement_defs(id)`. Set when `type = measure` to bind the reading captured at this step. |

> **`measure` steps** weave data capture into the manual: "Step 4 — record the time for
> 10 oscillations" renders an input bound to a measurement. Capture can also happen
> outside the manual in a dedicated data view; binding here is optional sugar.

## `measurement_defs`

Defines **what to record** — the schema of the data students collect.

| Column | Type | Notes |
| ------ | ---- | ----- |
| `id` | `uuid` PK | |
| `experiment_id` | `uuid` | FK → `experiments(id)` `ON DELETE CASCADE`. |
| `position` | `int` | Display order. |
| `name` | `text` | e.g. "Length of pendulum". |
| `symbol` | `text` | e.g. `L`. Used in formulas. **Unique per experiment.** |
| `unit` | `text` null | e.g. `m`, `s`, `°C`. |
| `data_type` | `data_type` enum default `number` | `number` / `integer` / `text` / `boolean`. |
| `trials` | `int` default `1` | How many repeated readings to take. |
| `min` / `max` | `numeric` null | Optional input validation. |
| `notes` | `text` null | Guidance shown near the input. |

## `calculation_defs`

Defines **derived quantities** computed from measurements.

| Column | Type | Notes |
| ------ | ---- | ----- |
| `id` | `uuid` PK | |
| `experiment_id` | `uuid` | FK → `experiments(id)` `ON DELETE CASCADE`. |
| `position` | `int` | |
| `name` | `text` | e.g. "Acceleration due to gravity". |
| `symbol` | `text` | e.g. `g`. **Unique per experiment.** May be referenced by later formulas. |
| `unit` | `text` null | |
| `expression` | `text` | Formula over symbols, e.g. `4*pi()^2*L/mean(T)^2`. |
| `per_trial` | `boolean` default `false` | If `true`, evaluate once per trial; else over aggregated values. |
| `expected_value` | `numeric` null | The "correct" answer, if known. |
| `tolerance` | `numeric` null | Acceptable deviation from `expected_value`. |
| `tolerance_type` | `tolerance_type` enum default `percent` | `absolute` or `percent`. |
| `notes` | `text` null | |

> **Formula engine (implementation note).** `expression` is stored as text and
> evaluated by a small, safe expression parser over the measurement/calculation symbols.
> Planned support: arithmetic, `pi()`, common functions, and trial aggregates
> (`mean`, `sum`, `min`, `max`, `stddev`). `per_trial` plus aggregate functions let an
> author choose "compute T per trial then average" vs "average t then compute". This
> engine is a build-time detail; the schema above is stable regardless of its internals.

## Apparatus

Apparatus is a **shared catalog** (reusable, with images/categories) **plus** the
ability to add ad-hoc items not yet catalogued — the "hybrid" model.

### `apparatus` (catalog)

| Column | Type | Notes |
| ------ | ---- | ----- |
| `id` | `uuid` PK | |
| `name` | `text` | e.g. "Digital stopwatch". |
| `category` | `text` null | e.g. "timing", "glassware". |
| `description` | `text` null | |
| `image_url` | `text` null | |
| `is_public` | `boolean` default `true` | Shareable catalog entry vs. private to its creator. |
| `created_by` | `uuid` | FK → `profiles(id)`. |
| `created_at` | `timestamptz` default `now()` | |

### `experiment_apparatus` (what an experiment needs)

| Column | Type | Notes |
| ------ | ---- | ----- |
| `id` | `uuid` PK | |
| `experiment_id` | `uuid` | FK → `experiments(id)` `ON DELETE CASCADE`. |
| `apparatus_id` | `uuid` null | FK → `apparatus(id)`. A catalog item… |
| `ad_hoc_name` | `text` null | …or a one-off item not in the catalog. |
| `quantity` | `numeric` default `1` | |
| `unit` | `text` null | e.g. `pcs`, `ml`. |
| `is_required` | `boolean` default `true` | Required vs optional. |
| `notes` | `text` null | |
| `position` | `int` | |

`CHECK (apparatus_id IS NOT NULL OR ad_hoc_name IS NOT NULL)` — a row is either a
catalog reference or an ad-hoc entry.

> **No substitutes mechanism.** Rather than model "acceptable alternatives," a teacher
> simply **customizes the experiment's apparatus list to match their inventory** —
> remove what they don't have, add what they do — before publishing a Lab. That edited
> list is what gets snapshotted onto the Lab.

## Lifecycle: fork → customize → publish

```text
Public experiment (someone else's, visibility = public)
   │  fork_experiment(source_id)         ← deep-copies steps, measurement_defs,
   ▼                                        calculation_defs, experiment_apparatus
My experiment (forked_from = source, visibility = private, created_by = me)
   │  edit freely — trim/add apparatus, tweak procedure, adjust formulas
   ├─ publish a Lab  ───────────────────▶ see labs.md (snapshot of this content)
   └─ (optional) set visibility = public ▶ others can now fork mine
```

- **Fork** is a server-side function (`fork_experiment`) that copies the experiment and
  all child rows into a new owned experiment, sets `forked_from`, and resets
  `visibility` to `private`. You only fork when you want to change something; otherwise a
  Lab can be published directly from any experiment you can see.
- **Publish (template)** is just flipping `visibility` to `public` and stamping
  `published_at`.

## RLS

| Table | SELECT | INSERT / UPDATE / DELETE |
| ----- | ------ | ------------------------ |
| `experiments` | `visibility = 'public'` **OR** `created_by = auth.uid()` | owner only (`created_by = auth.uid()`) |
| `experiment_steps`, `measurement_defs`, `calculation_defs`, `experiment_apparatus` | parent experiment is visible to the user | parent experiment is owned by the user |
| `apparatus` | `is_public = true` **OR** `created_by = auth.uid()` | owner only |

## Related

- Running an experiment → [labs.md](./labs.md)
- Recording & computing → [analysis.md](./analysis.md)
