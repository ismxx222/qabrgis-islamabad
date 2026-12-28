-- QabrGIS Islamabad: Add free-text plot_no and enable search by Plot Number & Serial/Grave Number
SET search_path = public, extensions;

ALTER TABLE public.graves ADD COLUMN IF NOT EXISTS plot_no TEXT;

CREATE INDEX IF NOT EXISTS idx_graves_plot_no_trgm ON public.graves USING GIN (plot_no gin_trgm_ops);
CREATE INDEX IF NOT EXISTS idx_graves_serial_no_trgm ON public.graves USING GIN (serial_no gin_trgm_ops);

DROP FUNCTION IF EXISTS public.search_graves(TEXT, TEXT, TEXT, INT, INT, INT, INT);

CREATE OR REPLACE FUNCTION public.search_graves(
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
    plot_no TEXT,
    serial_no TEXT,
    accuracy_source accuracy_tier,
    lat DOUBLE PRECISION,
    lng DOUBLE PRECISION,
    landmark_hint TEXT,
    submitted_by UUID,
    rank REAL
) LANGUAGE sql STABLE SET search_path = public, extensions AS $$
    SELECT
        g.id,
        g.short_code,
        g.deceased_name_en,
        g.deceased_name_ur,
        g.father_or_husband_name,
        g.death_year,
        c.slug,
        p.plot_code,
        COALESCE(g.plot_no, p.plot_code) AS plot_no,
        g.serial_no,
        g.accuracy_source,
        ST_Y(g.exact_point) AS lat,
        ST_X(g.exact_point) AS lng,
        g.landmark_notes_en AS landmark_hint,
        g.submitted_by,
        CASE WHEN q IS NULL OR btrim(q) = '' THEN 1.0::real
             WHEN g.plot_no ILIKE '%' || q || '%' OR g.serial_no ILIKE '%' || q || '%' THEN 1.2::real
             ELSE GREATEST(
                similarity(COALESCE(g.deceased_name_en, ''), q),
                similarity(COALESCE(g.deceased_name_ur, ''), q),
                similarity(COALESCE(g.father_or_husband_name, ''), q),
                similarity(COALESCE(g.plot_no, ''), q),
                similarity(COALESCE(g.serial_no, ''), q)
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
          OR g.plot_no ILIKE '%' || q || '%'
          OR p.plot_code ILIKE '%' || q || '%'
          OR g.serial_no ILIKE '%' || q || '%'
          OR g.deceased_name_en ILIKE '%' || q || '%'
          OR g.deceased_name_ur ILIKE '%' || q || '%'
          OR g.father_or_husband_name ILIKE '%' || q || '%'
          OR g.deceased_name_en % q
          OR g.deceased_name_ur % q
          OR g.father_or_husband_name % q
      )
    ORDER BY rank DESC, g.created_at DESC
    LIMIT limit_n OFFSET offset_n;
$$;
