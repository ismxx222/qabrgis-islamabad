import { supabase } from "./supabase";

/**
 * Sign up a new user via Supabase Auth.
 * Credentials are stored securely by Supabase Auth; `on_auth_user_created`
 * trigger automatically inserts a row into `public.users`.
 */
export async function signUpUser(email: string, password: string, fullName: string) {
  if (!supabase) throw new Error("Supabase not configured");
  const { data, error } = await supabase.auth.signUp({
    email,
    password,
    options: {
      data: { full_name: fullName },
    },
  });
  if (error) throw error;
  return data;
}

/** Sign in an existing user via Supabase Auth. */
export async function signInUser(email: string, password: string) {
  if (!supabase) throw new Error("Supabase not configured");
  const { data, error } = await supabase.auth.signInWithPassword({
    email,
    password,
  });
  if (error) throw error;
  return data;
}

/** Sign out current user. */
export async function signOutUser() {
  if (!supabase) throw new Error("Supabase not configured");
  const { error } = await supabase.auth.signOut();
  if (error) throw error;
}

/** Add a grave inside a selected cemetery as the signed-in user. */
export async function addCrowdGrave(input: {
  cemeteryId: string;
  deceasedNameEn: string;
  deceasedNameUr?: string;
  fatherOrHusbandName?: string;
  deathYear?: number;
  landmarkNotes?: string;
  lat: number;
  lng: number;
}) {
  if (!supabase) throw new Error("Supabase not configured");
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) throw new Error("Please sign in to add a grave.");

  const shortCode = "g" + crypto.randomUUID().replace(/-/g, "").slice(0, 7);

  const { data, error } = await supabase
    .from("graves")
    .insert({
      short_code: shortCode,
      cemetery_id: input.cemeteryId,
      deceased_name_en: input.deceasedNameEn,
      deceased_name_ur: input.deceasedNameUr ?? null,
      father_or_husband_name: input.fatherOrHusbandName ?? null,
      death_year: input.deathYear ?? null,
      landmark_notes_en: input.landmarkNotes ?? null,
      landmark_notes_ur: input.landmarkNotes ?? null,
      exact_point: `POINT(${input.lng} ${input.lat})`,
      accuracy_source: "community_pin",
      verification_status: "approved",
      visibility: "public",
      submitted_by: user.id,
    })
    .select()
    .single();

  if (error) throw error;
  return data;
}

/** Remove a grave added by the currently signed-in user (enforced by RLS). */
export async function removeOwnGrave(graveId: string) {
  if (!supabase) throw new Error("Supabase not configured");
  const { error } = await supabase.from("graves").delete().eq("id", graveId);
  if (error) throw error;
}
