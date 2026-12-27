-- QabrGIS Islamabad: Pilot Seed Data (H-11 & H-8 Islamabad)
-- Run via `supabase db reset` or in Supabase SQL Editor.

INSERT INTO cemeteries (slug, name_en, name_ur, authority, status, boundary, main_gate)
VALUES
(
    'h-11-islamabad',
    'H-11 Graveyard, Islamabad',
    'ایچ 11 قبرستان، اسلام آباد',
    'CDA',
    'active',
    ST_GeomFromText('POLYGON((73.0110 33.6620, 73.0160 33.6620, 73.0160 33.6660, 73.0110 33.6660, 73.0110 33.6620))', 4326),
    ST_GeomFromText('POINT(73.0135 33.6621)', 4326)
),
(
    'h-8-islamabad',
    'H-8 Graveyard, Islamabad',
    'ایچ 8 قبرستان، اسلام آباد',
    'CDA',
    'near_capacity',
    ST_GeomFromText('POLYGON((73.0610 33.6845, 73.0660 33.6845, 73.0660 33.6880, 73.0610 33.6880, 73.0610 33.6845))', 4326),
    ST_GeomFromText('POINT(73.0635 33.6846)', 4326)
)
ON CONFLICT (slug) DO NOTHING;

-- Pilot Blocks
INSERT INTO sections (cemetery_id, block_code, name_en, name_ur, community_type, polygon)
SELECT id, 'B04', 'Block B04 (Pilot)', 'بلاک بی 04 (پائلٹ)', 'muslim',
       ST_GeomFromText('POLYGON((73.0124 33.6628, 73.0144 33.6628, 73.0144 33.6644, 73.0124 33.6644, 73.0124 33.6628))', 4326)
FROM cemeteries WHERE slug = 'h-11-islamabad'
ON CONFLICT (cemetery_id, block_code) DO NOTHING;

INSERT INTO sections (cemetery_id, block_code, name_en, name_ur, community_type, polygon)
SELECT id, 'A02', 'Block A02 (Heritage)', 'بلاک اے 02 (تاریخی)', 'muslim',
       ST_GeomFromText('POLYGON((73.0626 33.6852, 73.0644 33.6852, 73.0644 33.6866, 73.0626 33.6866, 73.0626 33.6852))', 4326)
FROM cemeteries WHERE slug = 'h-8-islamabad'
ON CONFLICT (cemetery_id, block_code) DO NOTHING;

-- Landmarks
INSERT INTO landmarks (cemetery_id, name_en, name_ur, type, point)
SELECT id, 'Main Gate (Faqir Aipee Rd)', 'مرکزی گیٹ (فقیر ایپی روڈ)', 'gate', ST_GeomFromText('POINT(73.0135 33.6621)', 4326)
FROM cemeteries WHERE slug = 'h-11-islamabad'
UNION ALL
SELECT id, 'Janaza Mosque', 'نماز جنازہ مسجد', 'mosque', ST_GeomFromText('POINT(73.0134 33.6626)', 4326)
FROM cemeteries WHERE slug = 'h-11-islamabad'
UNION ALL
SELECT id, 'Large Neem Tree', 'بڑا نیم کا درخت', 'tree', ST_GeomFromText('POINT(73.0130 33.6634)', 4326)
FROM cemeteries WHERE slug = 'h-11-islamabad'
UNION ALL
SELECT id, 'Water Tap Station B04', 'پانی کا نل (بلاک B04)', 'water_tap', ST_GeomFromText('POINT(73.0139 33.6636)', 4326)
FROM cemeteries WHERE slug = 'h-11-islamabad';

-- Walkways
INSERT INTO walkways (cemetery_id, surface_type, path)
SELECT id, 'paved', ST_GeomFromText('LINESTRING(73.0135 33.6621, 73.0135 33.6644)', 4326)
FROM cemeteries WHERE slug = 'h-11-islamabad'
UNION ALL
SELECT id, 'earthen', ST_GeomFromText('LINESTRING(73.0124 33.6635, 73.0144 33.6635)', 4326)
FROM cemeteries WHERE slug = 'h-11-islamabad';

-- Sample Plot + Approved Graves
INSERT INTO plots (section_id, row_number, plot_number, plot_code, centroid, status)
SELECT s.id, 'R012', 'P008', 'ISB-H11-B04-R012-P008', ST_GeomFromText('POINT(73.01285 33.66341)', 4326), 'occupied'
FROM sections s JOIN cemeteries c ON c.id = s.cemetery_id WHERE c.slug = 'h-11-islamabad' AND s.block_code = 'B04'
ON CONFLICT (plot_code) DO NOTHING;

INSERT INTO graves (
    short_code, cemetery_id, plot_id, deceased_name_en, deceased_name_ur,
    father_or_husband_name, gender, death_date, death_year, serial_no,
    exact_point, accuracy_source, verification_status, visibility,
    landmark_notes_en, landmark_notes_ur
)
SELECT
    'k9m2p4x7', c.id, p.id,
    'Muhammad Aslam', 'محمد اسلم', 'Abdul Rehman', 'male', '2019-04-14', 2019, 'H11-2019-4812',
    ST_GeomFromText('POINT(73.01285 33.66341)', 4326),
    'drone_survey', 'approved', 'public',
    '3rd row west of Main Paved Path, 12m south-west of large neem tree',
    'مین پکی پگڈنڈی کے مغرب میں تیسری قطار، بڑے نیم کے درخت سے 12 میٹر جنوب مغرب'
FROM cemeteries c JOIN plots p ON p.plot_code = 'ISB-H11-B04-R012-P008'
WHERE c.slug = 'h-11-islamabad'
ON CONFLICT (short_code) DO NOTHING;
