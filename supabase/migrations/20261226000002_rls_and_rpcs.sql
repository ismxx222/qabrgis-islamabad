-- QabrGIS Islamabad: Row Level Security (RLS), Storage Buckets & PostGIS RPCs

-- Helper function for checking privileged roles from JWT app_metadata
CREATE OR REPLACE FUNCTION current_app_role()
RETURNS TEXT LANGUAGE sql STABLE AS $$
    SELECT COALESCE(auth.jwt() -> 'app_metadata' ->> 'role', 'contributor');
$$;

-- Enable RLS on all tables
ALTER TABLE cemeteries ENABLE ROW LEVEL SECURITY;
ALTER TABLE sections ENABLE ROW LEVEL SECURITY;
ALTER TABLE plots ENABLE ROW LEVEL SECURITY;
ALTER TABLE users ENABLE ROW LEVEL SECURITY;
ALTER TABLE graves ENABLE ROW LEVEL SECURITY;
ALTER TABLE grave_media ENABLE ROW LEVEL SECURITY;
ALTER TABLE family_links ENABLE ROW LEVEL SECURITY;
ALTER TABLE landmarks ENABLE ROW LEVEL SECURITY;
ALTER TABLE walkways ENABLE ROW LEVEL SECURITY;
ALTER TABLE issue_reports ENABLE ROW LEVEL SECURITY;
ALTER TABLE audit_logs ENABLE ROW LEVEL SECURITY;

-- Public read access for base spatial layers
CREATE POLICY "Public read cemeteries" ON cemeteries FOR SELECT USING (true);
CREATE POLICY "Admin manage cemeteries" ON cemeteries FOR ALL TO authenticated
    USING (current_app_role() = 'admin') WITH CHECK (current_app_role() = 'admin');

CREATE POLICY "Public read sections" ON sections FOR SELECT USING (true);
CREATE POLICY "Admin manage sections" ON sections FOR ALL TO authenticated
    USING (current_app_role() = 'admin') WITH CHECK (current_app_role() = 'admin');

CREATE POLICY "Public read landmarks" ON landmarks FOR SELECT USING (true);
CREATE POLICY "Admin manage landmarks" ON landmarks FOR ALL TO authenticated
    USING (current_app_role() IN ('moderator', 'admin')) WITH CHECK (current_app_role() IN ('moderator', 'admin'));

CREATE POLICY "Public read walkways" ON walkways FOR SELECT USING (true);
CREATE POLICY "Admin manage walkways" ON walkways FOR ALL TO authenticated
    USING (current_app_role() = 'admin') WITH CHECK (current_app_role() = 'admin');

CREATE POLICY "Public read plots" ON plots FOR SELECT USING (true);
CREATE POLICY "Surveyor insert plots" ON plots FOR INSERT TO authenticated
    WITH CHECK (current_app_role() IN ('surveyor', 'moderator', 'admin'));
CREATE POLICY "Moderator manage plots" ON plots FOR ALL TO authenticated
    USING (current_app_role() IN ('moderator', 'admin')) WITH CHECK (current_app_role() IN ('moderator', 'admin'));

-- Users
CREATE POLICY "Users view own profile" ON users FOR SELECT TO authenticated
    USING (id = auth.uid() OR current_app_role() IN ('moderator', 'admin'));

-- Graves
CREATE POLICY "Public read approved public graves" ON graves FOR SELECT
    USING (visibility = 'public' AND verification_status = 'approved');

CREATE POLICY "Contributors read own submissions" ON graves FOR SELECT TO authenticated
    USING (submitted_by = auth.uid());

CREATE POLICY "Contributors suggest pending graves" ON graves FOR INSERT TO authenticated
    WITH CHECK (
        submitted_by = auth.uid()
        AND verification_status = 'pending_review'
        AND accuracy_source = 'community_pin'
    );

CREATE POLICY "Surveyors insert field graves" ON graves FOR INSERT TO authenticated
    WITH CHECK (
        current_app_role() = 'surveyor'
        AND submitted_by = auth.uid()
        AND verification_status = 'pending_review'
    );

CREATE POLICY "Moderators and admins manage all graves" ON graves FOR ALL TO authenticated
    USING (current_app_role() IN ('moderator', 'admin'))
    WITH CHECK (current_app_role() IN ('moderator', 'admin'));

-- Grave media
CREATE POLICY "Public read non-private media of approved graves" ON grave_media FOR SELECT
    USING (
        media_type <> 'certificate_private'
        AND EXISTS (
            SELECT 1 FROM graves g
            WHERE g.id = grave_media.grave_id
              AND g.visibility = 'public'
              AND g.verification_status = 'approved'
        )
    );

CREATE POLICY "Authenticated upload media for own graves" ON grave_media FOR INSERT TO authenticated
    WITH CHECK (
        uploaded_by = auth.uid()
        AND (
            current_app_role() IN ('surveyor', 'moderator', 'admin')
            OR EXISTS (SELECT 1 FROM graves g WHERE g.id = grave_media.grave_id AND g.submitted_by = auth.uid())
        )
    );

-- Family links
CREATE POLICY "Public read family links" ON family_links FOR SELECT USING (true);
CREATE POLICY "Moderator manage family links" ON family_links FOR ALL TO authenticated
    USING (current_app_role() IN ('moderator', 'admin')) WITH CHECK (current_app_role() IN ('moderator', 'admin'));

-- Issue reports
CREATE POLICY "Authenticated submit issue report" ON issue_reports FOR INSERT TO authenticated WITH CHECK (true);
CREATE POLICY "Moderator manage issue reports" ON issue_reports FOR ALL TO authenticated
    USING (current_app_role() IN ('moderator', 'admin')) WITH CHECK (current_app_role() IN ('moderator', 'admin'));

-- Audit logs (read-only for admin, written by SECURITY DEFINER RPCs)
CREATE POLICY "Admin read audit logs" ON audit_logs FOR SELECT TO authenticated
    USING (current_app_role() = 'admin');

-- =====================================================================
-- Storage Buckets (safe idempotent creation)
-- =====================================================================
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES
    ('grave-media-public', 'grave-media-public', true, 1048576, ARRAY['image/webp', 'image/jpeg']),
    ('grave-media-private', 'grave-media-private', false, 2097152, ARRAY['image/webp', 'image/jpeg', 'application/pdf'])
ON CONFLICT (id) DO NOTHING;

-- =====================================================================
-- Core PostGIS & Search RPC Functions
-- =====================================================================

-- 1. Multilingual Fuzzy Grave Search
CREATE OR REPLACE FUNCTION search_graves(
    q TEXT DEFAULT NULL,
    cemetery_slug TEXT DEFAULT NULL,
    block_code TEXT DEFAULT NULL,
    year_from INT DEFAULT NULL,
    year_to INT DEFAULT NULL,
    limit_n INT DEFAULT 20,
    offset_n INT DEFAULT 0
)
RETURNS TABLE (
    short_code TEXT,
    deceased_name_en TEXT,
    deceased_name_ur TEXT,
    father_or_husband_name TEXT,
    death_year INT,
    cemetery_slug_out TEXT,
    plot_code TEXT,
    accuracy_source accuracy_tier,
    lat DOUBLE PRECISION,
    lng DOUBLE PRECISION,
    landmark_hint TEXT,
    rank REAL
) LANGUAGE sql STABLE AS $$
    SELECT
        g.short_code,
        g.deceased_name_en,
        g.deceased_name_ur,
        g.father_or_husband_name,
        g.death_year,
        c.slug,
        p.plot_code,
        g.accuracy_source,
        ST_Y(g.exact_point) AS lat,
        ST_X(g.exact_point) AS lng,
        g.landmark_notes_en AS landmark_hint,
        CASE WHEN q IS NULL OR btrim(q) = '' THEN 1.0::real
             ELSE GREATEST(
                similarity(COALESCE(g.deceased_name_en, ''), q),
                similarity(COALESCE(g.deceased_name_ur, ''), q),
                similarity(COALESCE(g.father_or_husband_name, ''), q)
             )
        END AS rank
    FROM graves g
    JOIN cemeteries c ON c.id = g.cemetery_id
    LEFT JOIN plots p ON p.id = g.plot_id
    LEFT JOIN sections s ON s.id = p.section_id
    WHERE g.visibility = 'public'
      AND g.verification_status = 'approved'
      AND (cemetery_slug IS NULL OR c.slug = cemetery_slug)
      AND (block_code IS NULL OR s.block_code = block_code)
      AND (year_from IS NULL OR g.death_year >= year_from)
      AND (year_to IS NULL OR g.death_year <= year_to)
      AND (
          q IS NULL OR btrim(q) = ''
          OR g.serial_no ILIKE '%' || q || '%'
          OR g.deceased_name_en ILIKE '%' || q || '%'
          OR g.deceased_name_ur ILIKE '%' || q || '%'
          OR g.deceased_name_en % q
          OR g.deceased_name_ur % q
          OR g.father_or_husband_name % q
      )
    ORDER BY rank DESC, g.death_year DESC NULLS LAST
    LIMIT limit_n OFFSET offset_n;
$$;

-- 2. Cemetery Layers GeoJSON FeatureCollection
CREATE OR REPLACE FUNCTION get_cemetery_layers_geojson(target_slug TEXT)
RETURNS JSONB LANGUAGE sql STABLE AS $$
    WITH cem AS (SELECT id FROM cemeteries WHERE slug = target_slug LIMIT 1),
    features AS (
        SELECT jsonb_build_object(
            'type', 'Feature',
            'geometry', ST_AsGeoJSON(s.polygon)::jsonb,
            'properties', jsonb_build_object('layer', 'section', 'block_code', s.block_code, 'name_en', s.name_en, 'name_ur', s.name_ur, 'community_type', s.community_type)
        ) AS feat
        FROM sections s JOIN cem ON s.cemetery_id = cem.id
        UNION ALL
        SELECT jsonb_build_object(
            'type', 'Feature',
            'geometry', ST_AsGeoJSON(l.point)::jsonb,
            'properties', jsonb_build_object('layer', 'landmark', 'name_en', l.name_en, 'name_ur', l.name_ur, 'type', l.type)
        ) AS feat
        FROM landmarks l JOIN cem ON l.cemetery_id = cem.id
        UNION ALL
        SELECT jsonb_build_object(
            'type', 'Feature',
            'geometry', ST_AsGeoJSON(w.path)::jsonb,
            'properties', jsonb_build_object('layer', 'walkway', 'surface_type', w.surface_type)
        ) AS feat
        FROM walkways w JOIN cem ON w.cemetery_id = cem.id
    )
    SELECT jsonb_build_object('type', 'FeatureCollection', 'features', COALESCE(jsonb_agg(feat), '[]'::jsonb))
    FROM features;
$$;

-- 3. Viewport-bounded Plot Polygons
CREATE OR REPLACE FUNCTION get_plots_in_bbox(
    target_slug TEXT,
    min_lng DOUBLE PRECISION,
    min_lat DOUBLE PRECISION,
    max_lng DOUBLE PRECISION,
    max_lat DOUBLE PRECISION
)
RETURNS JSONB LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object(
        'type', 'FeatureCollection',
        'features', COALESCE(jsonb_agg(jsonb_build_object(
            'type', 'Feature',
            'geometry', ST_AsGeoJSON(COALESCE(p.polygon, p.centroid))::jsonb,
            'properties', jsonb_build_object('plot_code', p.plot_code, 'row_number', p.row_number, 'plot_number', p.plot_number, 'status', p.status)
        )), '[]'::jsonb)
    )
    FROM plots p
    JOIN sections s ON s.id = p.section_id
    JOIN cemeteries c ON c.id = s.cemetery_id
    WHERE c.slug = target_slug
      AND p.centroid && ST_MakeEnvelope(min_lng, min_lat, max_lng, max_lat, 4326);
$$;

-- 4. Full Grave Detail + Nearest 3 Landmarks (enforces unlisted share_token)
CREATE OR REPLACE FUNCTION get_grave_detail(target_short_code TEXT, token TEXT DEFAULT NULL)
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER AS $$
DECLARE
    g RECORD;
    nearest JSONB;
    links JSONB;
    media JSONB;
BEGIN
    SELECT gr.*, c.slug AS cemetery_slug, c.name_en AS cemetery_name_en, c.name_ur AS cemetery_name_ur,
           ST_Y(c.main_gate) AS gate_lat, ST_X(c.main_gate) AS gate_lng, p.plot_code
    INTO g
    FROM graves gr
    JOIN cemeteries c ON c.id = gr.cemetery_id
    LEFT JOIN plots p ON p.id = gr.plot_id
    WHERE gr.short_code = target_short_code
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN NULL;
    END IF;

    IF g.visibility = 'unlisted' AND (token IS NULL OR token <> g.share_token) THEN
        IF current_app_role() NOT IN ('moderator', 'admin') THEN
            RETURN jsonb_build_object('error', 'unauthorized_unlisted');
        END IF;
    END IF;

    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO nearest
    FROM (
        SELECT l.name_en, l.name_ur, l.type,
               ROUND(ST_Distance(l.point::geography, g.exact_point::geography)::numeric, 1) AS distance_m
        FROM landmarks l
        WHERE l.cemetery_id = g.cemetery_id
        ORDER BY l.point <-> g.exact_point
        LIMIT 3
    ) t;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'short_code', rg.short_code,
        'deceased_name_en', rg.deceased_name_en,
        'relation_label', fl.relation_label,
        'relative_hint', fl.relative_hint
    )), '[]'::jsonb) INTO links
    FROM family_links fl
    JOIN graves rg ON rg.id = fl.related_grave_id
    WHERE fl.grave_id = g.id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'media_type', m.media_type,
        'object_key', m.object_key
    )), '[]'::jsonb) INTO media
    FROM grave_media m
    WHERE m.grave_id = g.id AND m.media_type <> 'certificate_private';

    RETURN jsonb_build_object(
        'short_code', g.short_code,
        'deceased_name_en', g.deceased_name_en,
        'deceased_name_ur', g.deceased_name_ur,
        'father_or_husband_name', g.father_or_husband_name,
        'death_date', g.death_date,
        'death_year', g.death_year,
        'serial_no', g.serial_no,
        'is_notable', g.is_notable,
        'bio_short', g.bio_short,
        'cemetery_slug', g.cemetery_slug,
        'cemetery_name_en', g.cemetery_name_en,
        'cemetery_name_ur', g.cemetery_name_ur,
        'plot_code', g.plot_code,
        'accuracy_source', g.accuracy_source,
        'verification_status', g.verification_status,
        'lat', ST_Y(g.exact_point),
        'lng', ST_X(g.exact_point),
        'gate_lat', g.gate_lat,
        'gate_lng', g.gate_lng,
        'landmark_notes_en', g.landmark_notes_en,
        'landmark_notes_ur', g.landmark_notes_ur,
        'nearest_landmarks', nearest,
        'family_links', links,
        'media', media
    );
END;
$$;

-- 5. Moderator Atomic Verify + Audit Log
CREATE OR REPLACE FUNCTION verify_grave(target_grave_id UUID, new_status verification_status, note TEXT DEFAULT NULL)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER AS $$
DECLARE
    old_status verification_status;
BEGIN
    IF current_app_role() NOT IN ('moderator', 'admin') THEN
        RAISE EXCEPTION 'Forbidden: moderator role required';
    END IF;

    SELECT verification_status INTO old_status FROM graves WHERE id = target_grave_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Grave not found';
    END IF;

    UPDATE graves
    SET verification_status = new_status,
        verified_by = auth.uid(),
        updated_at = now()
    WHERE id = target_grave_id;

    INSERT INTO audit_logs (actor_id, entity_type, entity_id, action, diff_json)
    VALUES (auth.uid(), 'grave', target_grave_id, new_status::text,
            jsonb_build_object('from', old_status, 'to', new_status, 'note', note));
END;
$$;
