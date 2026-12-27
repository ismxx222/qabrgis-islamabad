-- QabrGIS Islamabad: Crowd-Sourced Access Update
-- Allows signed-in users (via Supabase Auth) to:
--   1. Create their own profile automatically on sign-up (already handled by trigger `on_auth_user_created`).
--   2. Add a grave directly inside any Islamabad graveyard (immediately searchable by others).
--   3. Edit or remove (DELETE) only the graves they themselves added (`submitted_by = auth.uid()`).

-- Drop the stricter pending-only insert policy from initial migration if present
DROP POLICY IF EXISTS "Contributors suggest pending graves" ON graves;
DROP POLICY IF EXISTS "Contributors read own submissions" ON graves;

-- Anyone (logged in or guest) can search & read public graves
DROP POLICY IF EXISTS "Public read approved public graves" ON graves;
CREATE POLICY "Public read public graves" ON graves FOR SELECT
    USING (visibility = 'public' AND verification_status <> 'rejected');

-- Logged-in user can read their own graves (even if unlisted)
CREATE POLICY "Users read own graves" ON graves FOR SELECT TO authenticated
    USING (submitted_by = auth.uid());

-- Logged-in user can add a grave under their own user ID
CREATE POLICY "Users insert own graves" ON graves FOR INSERT TO authenticated
    WITH CHECK (
        submitted_by = auth.uid()
        AND visibility IN ('public', 'unlisted')
    );

-- Logged-in user can update their own graves
CREATE POLICY "Users update own graves" ON graves FOR UPDATE TO authenticated
    USING (submitted_by = auth.uid())
    WITH CHECK (submitted_by = auth.uid());

-- Logged-in user can delete/remove ONLY their own graves
CREATE POLICY "Users delete own graves" ON graves FOR DELETE TO authenticated
    USING (submitted_by = auth.uid());

-- Also expose `submitted_by` in search_graves so UI can show "Remove" button only to owner
DROP FUNCTION IF EXISTS search_graves(TEXT, TEXT, TEXT, INT, INT, INT, INT);

CREATE OR REPLACE FUNCTION search_graves(
    q TEXT DEFAULT NULL,
    cemetery_slug TEXT DEFAULT NULL,
    block_code TEXT DEFAULT NULL,
    year_from INT DEFAULT NULL,
    year_to INT DEFAULT NULL,
    limit_n INT DEFAULT 50,
    offset_n INT DEFAULT 0
)
RETURNS TABLE (
    id UUID,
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
    submitted_by UUID,
    rank REAL
) LANGUAGE sql STABLE AS $$
    SELECT
        g.id,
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
        g.submitted_by,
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
      AND g.verification_status <> 'rejected'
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
    ORDER BY rank DESC, g.created_at DESC
    LIMIT limit_n OFFSET offset_n;
$$;
