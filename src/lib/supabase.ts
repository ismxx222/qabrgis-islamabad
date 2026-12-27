import { createClient } from "@supabase/supabase-js";

const supabaseUrl = process.env.NEXT_PUBLIC_SUPABASE_URL ?? "";
const supabaseAnonKey = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY ?? "";

export const isSupabaseConfigured = Boolean(supabaseUrl && supabaseAnonKey);

export const supabase = isSupabaseConfigured
  ? createClient(supabaseUrl, supabaseAnonKey)
  : null;

export interface GraveSearchResult {
  short_code: string;
  deceased_name_en: string;
  deceased_name_ur: string | null;
  father_or_husband_name: string | null;
  death_year: number | null;
  cemetery_slug_out: string;
  plot_code: string | null;
  accuracy_source: "drone_survey" | "official_verified" | "community_pin";
  lat: number;
  lng: number;
  landmark_hint: string | null;
  rank: number;
}

export async function searchGraves(params: {
  q?: string;
  cemeterySlug?: string;
  blockCode?: string;
  yearFrom?: number;
  yearTo?: number;
  limit?: number;
  offset?: number;
}): Promise<GraveSearchResult[]> {
  if (!supabase) {
    throw new Error("Supabase environment variables are not configured.");
  }

  const { data, error } = await supabase.rpc("search_graves", {
    q: params.q ?? null,
    cemetery_slug: params.cemeterySlug ?? null,
    block_code: params.blockCode ?? null,
    year_from: params.yearFrom ?? null,
    year_to: params.yearTo ?? null,
    limit_n: params.limit ?? 20,
    offset_n: params.offset ?? 0,
  });

  if (error) throw error;
  return (data ?? []) as GraveSearchResult[];
}
