# Profiles (Identity)

Identity in LabMate is deliberately thin. There are **no organizations, schools, or
courses** — just users. A single person can author experiments, host labs, and join
other people's labs. Roles (host / TA / student) are **per-lab**, not global; they live
on [`lab_participants`](./labs.md#lab_participants), not here.

Authentication is **Supabase Auth**. Every profile is backed by a row in `auth.users`.

## `profiles`

Extends `auth.users` with app-facing fields. One row per authenticated identity
(including guests).

| Column | Type | Notes |
| ------ | ---- | ----- |
| `id` | `uuid` PK | Equals `auth.users.id`. FK → `auth.users(id)` `ON DELETE CASCADE`. |
| `display_name` | `text` | Shown everywhere. For guests, the nickname they typed when joining. |
| `avatar_url` | `text` null | Optional. |
| `bio` | `text` null | Optional. |
| `is_guest` | `boolean` default `false` | `true` while the underlying auth user is anonymous. Flipped to `false` on account conversion. |
| `created_at` | `timestamptz` default `now()` | |
| `updated_at` | `timestamptz` | Maintained by trigger. |

## How a profile is created

A trigger keeps `profiles` in lockstep with `auth.users` so the app never has to
create profiles by hand:

```text
auth.users INSERT ──▶ trigger handle_new_user() ──▶ INSERT INTO profiles
    (display_name from metadata or "Guest", is_guest = NEW.is_anonymous)
```

`display_name` is seeded from sign-up metadata (`raw_user_meta_data.display_name`) or
the nickname passed at anonymous sign-in, falling back to `"Guest"`.

## Guests

Guests let students join a class lab with **just a join code + nickname**, no signup —
the Kahoot experience. We implement them with **Supabase anonymous sign-in** rather
than a separate guest table:

```ts
// Student joins a lab without an account
const { data } = await supabase.auth.signInAnonymously({
  options: { data: { display_name: nickname } }
});
// -> creates auth.users row (is_anonymous = true)
// -> trigger creates profiles row (is_guest = true)
```

Why anonymous auth instead of a bespoke guest identity:

- Guests get a **real `auth.uid()`**, so every RLS policy works for them with no
  special-casing.
- Their group membership and recorded `readings` are owned by a stable identity.
- A guest can later **upgrade to a permanent account** without losing their history:

  ```ts
  await supabase.auth.updateUser({ email, password }); // links a real identity
  // then flip profiles.is_guest = false
  ```

Whether guests are allowed is decided **per lab** by the host via
[`labs.allow_guests`](./labs.md#labs). If guests are disallowed, the join flow requires
a non-anonymous session. That gate reads the **signed `is_anonymous` JWT claim**
(authoritative) rather than the `is_guest` column — users can edit their own profile, so
`is_guest` is a convenience flag only and must never be the sole basis for access.

## RLS

| Operation | Policy |
| --------- | ------ |
| `SELECT` | **Public.** Profiles are world-readable so we can show experiment authors, hosts, and group members by name. (Only non-sensitive columns live here.) |
| `INSERT` | Done by the `handle_new_user` trigger (security definer), not by clients directly. |
| `UPDATE` | `auth.uid() = id` — you may only edit your own profile. |
| `DELETE` | Not exposed; account deletion cascades from `auth.users`. |

## Open questions / future

- **Public username/handle** for shareable author pages (`/@handle`) — not modeled yet.
- **Reputation / authorship stats** (forks received, labs hosted) — derivable later; no
  columns reserved now.

## Related

- Roles within a lab → [labs.md › lab_participants](./labs.md#lab_participants)
- Who authored an experiment → [experiments.md](./experiments.md)
