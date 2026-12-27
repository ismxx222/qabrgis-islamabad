# QabrGIS Islamabad — Supabase + GIS Backend Scaffold

Ready-to-deploy Supabase backend and pilot seed data generated from the approved **End-to-End Technical & Product Specification**.

## Structure

```text
qabrgis-islamabad/
├── .env.example
├── src/lib/supabase.ts                                  # Typed Supabase RPC client wrapper
└── supabase/
    ├── config.toml                                      # Local Supabase CLI config
    ├── seed.sql                                         # Pilot seed data (H-11 & H-8 Islamabad)
    ├── migrations/
    │   ├── 20261226000001_initial_schema.sql            # PostGIS tables, enums, triggers & indexes
    │   └── 20261226000002_rls_and_rpcs.sql              # RLS policies, storage buckets & SQL RPCs
    └── functions/
        └── report-issue/index.ts                        # Rate-limited public issue reporting Edge Function
```

## Quick Start (Local Supabase CLI)

```bash
# 1. Start local Supabase stack (PostgreSQL + PostGIS + Auth + Storage)
supabase start

# 2. Apply migrations & pilot seed data
supabase db reset

# 3. Generate TypeScript types from schema
supabase gen types typescript --local > src/lib/database.types.ts

# 4. Deploy Edge Function (when linked to a remote Supabase project)
supabase functions deploy report-issue
```

## Production Push

```bash
supabase link --project-ref <YOUR_PROJECT_REF>
supabase db push
```
