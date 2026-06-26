# LabMate

Monorepo for the LabMate project.

## Structure

```
labmate/
├── apps/
│   └── web/          # SvelteKit frontend (Svelte 5 + TypeScript + Tailwind)
├── packages/         # Shared packages (future)
└── supabase/         # Supabase backend (migrations, config, edge functions)
```

## Prerequisites

- Node `>=20` (see `.nvmrc`)
- pnpm `>=9`
- [Supabase CLI](https://supabase.com/docs/guides/cli) (or use `npx supabase`)
- Docker (for running Supabase locally)

## Getting started

```bash
pnpm install

# Copy env and fill in values
cp apps/web/.env.example apps/web/.env

# Run the frontend
pnpm dev
```

## Supabase

The hosted project lives at `https://cawstjuljfusmxnawvet.supabase.co`.

```bash
# Start the local Supabase stack (requires Docker)
pnpm db:start

# Link to the hosted project (one-time)
supabase link --project-ref cawstjuljfusmxnawvet

# Apply local migrations to the hosted DB
pnpm db:push

# Regenerate TypeScript types from the local schema
pnpm db:types
```

## Scripts

| Command          | Description                                  |
| ---------------- | -------------------------------------------- |
| `pnpm dev`       | Start the SvelteKit dev server               |
| `pnpm build`     | Build the frontend                           |
| `pnpm check`     | Type-check the frontend                      |
| `pnpm db:start`  | Start local Supabase                         |
| `pnpm db:reset`  | Reset local DB and re-run migrations + seed  |
| `pnpm db:types`  | Generate TS types from the local schema      |
