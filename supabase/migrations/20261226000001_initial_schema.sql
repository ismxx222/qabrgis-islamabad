-- QabrGIS Islamabad: Initial Spatial Schema (PostgreSQL 15 + PostGIS)
CREATE EXTENSION IF NOT EXISTS postgis;
CREATE EXTENSION IF NOT EXISTS pg_trgm;
CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- Enums
DO $$ BEGIN
    CREATE TYPE plot_status AS ENUM ('occupied', 'reserved', 'available', 'unusable');
EXCEPTION WHEN duplicate_object THEN null; END $$;

DO $$ BEGIN
    CREATE TYPE accuracy_tier AS ENUM ('drone_survey', 'official_verified', 'community_pin');
EXCEPTION WHEN duplicate_object THEN null; END $$;

DO $$ BEGIN
    CREATE TYPE verification_status AS ENUM ('pending_review', 'approved', 'rejected', 'needs_edit');
EXCEPTION WHEN duplicate_object THEN null; END $$;

DO $$ BEGIN
    CREATE TYPE media_type AS ENUM ('headstone', 'landmark_wide', 'certificate_private');
EXCEPTION WHEN duplicate_object THEN null; END $$;

DO $$ BEGIN
    CREATE TYPE user_role AS ENUM ('contributor', 'surveyor', 'moderator', 'admin');
EXCEPTION WHEN duplicate_object THEN null; END $$;

-- 1. Cemeteries
CREATE TABLE IF NOT EXISTS cemeteries (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    slug            TEXT UNIQUE NOT NULL,
    name_en         TEXT NOT NULL,
    name_ur         TEXT NOT NULL,
    authority       TEXT DEFAULT 'CDA',
    status          TEXT DEFAULT 'active',          -- active | near_capacity | planned
    boundary        GEOMETRY(Polygon, 4326) NOT NULL,
    main_gate       GEOMETRY(Point, 4326) NOT NULL,
    pmtiles_url     TEXT,
    created_at      TIMESTAMPTZ DEFAULT now()
);

-- 2. Sections / Blocks
CREATE TABLE IF NOT EXISTS sections (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    cemetery_id     UUID NOT NULL REFERENCES cemeteries(id) ON DELETE CASCADE,
    block_code      TEXT NOT NULL,
    name_en         TEXT,
    name_ur         TEXT,
    community_type  TEXT DEFAULT 'muslim',
    polygon         GEOMETRY(Polygon, 4326) NOT NULL,
    UNIQUE(cemetery_id, block_code)
);

-- 3. Plots (individual grave slots)
CREATE TABLE IF NOT EXISTS plots (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    section_id      UUID NOT NULL REFERENCES sections(id) ON DELETE CASCADE,
    row_number      TEXT NOT NULL,
    plot_number     TEXT NOT NULL,
    plot_code       TEXT UNIQUE NOT NULL,           -- e.g. ISB-H11-B04-R01-P01
    polygon         GEOMETRY(Polygon, 4326),
    centroid        GEOMETRY(Point, 4326) NOT NULL,
    status          plot_status DEFAULT 'occupied',
    UNIQUE(section_id, row_number, plot_number)
);

-- 4. Users profile mirror (synced with auth.users)
CREATE TABLE IF NOT EXISTS users (
    id              UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    email           TEXT UNIQUE NOT NULL,
    display_name    TEXT NOT NULL,
    role            user_role DEFAULT 'contributor',
    created_at      TIMESTAMPTZ DEFAULT now()
);

-- Trigger to auto-create public.users row on signup
CREATE OR REPLACE FUNCTION handle_new_user()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER AS $$
BEGIN
    INSERT INTO public.users (id, email, display_name, role)
    VALUES (
        NEW.id,
        COALESCE(NEW.email, ''),
        COALESCE(NEW.raw_user_meta_data ->> 'full_name', split_part(COALESCE(NEW.email, 'User'), '@', 1)),
        COALESCE((NEW.raw_app_meta_data ->> 'role')::user_role, 'contributor')
    )
    ON CONFLICT (id) DO NOTHING;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
    AFTER INSERT ON auth.users
    FOR EACH ROW EXECUTE FUNCTION handle_new_user();

-- 5. Graves
CREATE TABLE IF NOT EXISTS graves (
    id                      UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    short_code              TEXT UNIQUE NOT NULL,
    cemetery_id             UUID NOT NULL REFERENCES cemeteries(id),
    plot_id                 UUID REFERENCES plots(id) ON DELETE SET NULL,
    deceased_name_en        TEXT NOT NULL,
    deceased_name_ur        TEXT,
    father_or_husband_name  TEXT,
    gender                  TEXT CHECK (gender IN ('male', 'female', 'child', 'unknown')),
    death_date              DATE,
    death_year              INT CHECK (death_year BETWEEN 1800 AND 2100),
    serial_no               TEXT,
    is_notable              BOOLEAN DEFAULT false,
    bio_short               TEXT,
    exact_point             GEOMETRY(Point, 4326) NOT NULL,
    accuracy_source         accuracy_tier DEFAULT 'community_pin',
    gps_error_meters        NUMERIC(5,2),
    verification_status     verification_status DEFAULT 'pending_review',
    visibility              TEXT DEFAULT 'public' CHECK (visibility IN ('public', 'unlisted')),
    share_token             TEXT,
    landmark_notes_en       TEXT,
    landmark_notes_ur       TEXT,
    submitted_by            UUID REFERENCES users(id),
    verified_by             UUID REFERENCES users(id),
    created_at              TIMESTAMPTZ DEFAULT now(),
    updated_at              TIMESTAMPTZ DEFAULT now()
);

-- 6. Grave Media
CREATE TABLE IF NOT EXISTS grave_media (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    grave_id        UUID NOT NULL REFERENCES graves(id) ON DELETE CASCADE,
    media_type      media_type NOT NULL,
    object_key      TEXT NOT NULL,
    width_px        INT,
    height_px       INT,
    uploaded_by     UUID REFERENCES users(id),
    created_at      TIMESTAMPTZ DEFAULT now()
);

-- 7. Family / Nearby Grave Links
CREATE TABLE IF NOT EXISTS family_links (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    grave_id        UUID NOT NULL REFERENCES graves(id) ON DELETE CASCADE,
    related_grave_id UUID NOT NULL REFERENCES graves(id) ON DELETE CASCADE,
    relation_label  TEXT NOT NULL,
    relative_hint   TEXT,
    CHECK (grave_id <> related_grave_id)
);

-- 8. Landmarks & Walkways
CREATE TABLE IF NOT EXISTS landmarks (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    cemetery_id     UUID NOT NULL REFERENCES cemeteries(id) ON DELETE CASCADE,
    name_en         TEXT NOT NULL,
    name_ur         TEXT,
    type            TEXT NOT NULL,                  -- gate | mosque | tree | water_tap | parking | office
    point           GEOMETRY(Point, 4326) NOT NULL
);

CREATE TABLE IF NOT EXISTS walkways (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    cemetery_id     UUID NOT NULL REFERENCES cemeteries(id) ON DELETE CASCADE,
    surface_type    TEXT DEFAULT 'paved',
    path            GEOMETRY(LineString, 4326) NOT NULL
);

-- 9. Issue Reports & Audit Logs
CREATE TABLE IF NOT EXISTS issue_reports (
    id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    grave_id         UUID NOT NULL REFERENCES graves(id) ON DELETE CASCADE,
    reason           TEXT NOT NULL,
    description      TEXT,
    suggested_point  GEOMETRY(Point, 4326),
    status           TEXT DEFAULT 'open' CHECK (status IN ('open', 'resolved', 'dismissed')),
    reporter_ip_hash TEXT,
    resolved_by      UUID REFERENCES users(id),
    created_at       TIMESTAMPTZ DEFAULT now()
);

CREATE TABLE IF NOT EXISTS audit_logs (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    actor_id        UUID REFERENCES users(id),
    entity_type     TEXT NOT NULL,
    entity_id       UUID NOT NULL,
    action          TEXT NOT NULL,
    diff_json       JSONB,
    created_at      TIMESTAMPTZ DEFAULT now()
);

-- Spatial & Search Indexes
CREATE INDEX IF NOT EXISTS idx_cemeteries_boundary ON cemeteries USING GIST (boundary);
CREATE INDEX IF NOT EXISTS idx_sections_polygon ON sections USING GIST (polygon);
CREATE INDEX IF NOT EXISTS idx_plots_polygon ON plots USING GIST (polygon);
CREATE INDEX IF NOT EXISTS idx_plots_centroid ON plots USING GIST (centroid);
CREATE INDEX IF NOT EXISTS idx_graves_point ON graves USING GIST (exact_point);
CREATE INDEX IF NOT EXISTS idx_graves_name_en_trgm ON graves USING GIN (deceased_name_en gin_trgm_ops);
CREATE INDEX IF NOT EXISTS idx_graves_name_ur_trgm ON graves USING GIN (deceased_name_ur gin_trgm_ops);
CREATE INDEX IF NOT EXISTS idx_graves_father_trgm ON graves USING GIN (father_or_husband_name gin_trgm_ops);
CREATE INDEX IF NOT EXISTS idx_graves_filters ON graves (cemetery_id, death_year, verification_status, visibility);
