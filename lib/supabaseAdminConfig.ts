type SupabaseAdminEnvironment = {
  SUPABASE_URL?: string;
  NEXT_PUBLIC_SUPABASE_URL?: string;
  SUPABASE_SERVICE_ROLE_KEY?: string;
};

const TEST_SUPABASE_URL = "https://vlvyqdjhzdcxatilbdiv.supabase.co";
const TEST_ONLY_PREVIEW_BRANCHES = new Set([
  "fix/couples-membership-date-correction",
  "feature/fixed-price-vouchers-20261206",
  "feature/gym-cover-photo-20261204",
  "fix/renewal-preselected-duration-20261201",
  "fix/renewal-navigation-cache-20261201",
  "fix/renewal-payment-card-credential-20261201",
  "feature/payment-print-sign-activate-v3-20261130",
  "fix/member-bottom-nav-community-20261130",
  "fix/voucher-months-days-20261130",
  "feature/updated-membership-copy-20261130",
  "feature/decimal-vouchers-standalone-20261130",
  "fix/eod-card-closing-display-20261130",
  "feature/tablet-enrollment-membership-settings",
  "feature/launch-member-reconciliation",
  "feature/protected-developer-account",
  "feature/reserved-member-number-on-first-print",
  "feature/super-admin-card-release",
]);

export function resolveSupabaseAdminConfig(env: SupabaseAdminEnvironment) {
  const supabaseUrl = env.SUPABASE_URL || env.NEXT_PUBLIC_SUPABASE_URL;
  const serviceRoleKey = env.SUPABASE_SERVICE_ROLE_KEY;

  if (
    process.env.VERCEL_ENV === "preview" &&
    TEST_ONLY_PREVIEW_BRANCHES.has(process.env.VERCEL_GIT_COMMIT_REF || "") &&
    (
      supabaseUrl !== TEST_SUPABASE_URL ||
      (env.NEXT_PUBLIC_SUPABASE_URL &&
        env.NEXT_PUBLIC_SUPABASE_URL !== TEST_SUPABASE_URL)
    )
  ) {
    // Fail closed before creating any Supabase service-role client.
    throw new Error("BGM TEST-only Preview: Supabase configuration does not point exclusively to TEST.");
  }

  if (!supabaseUrl || !serviceRoleKey) return null;

  return {
    supabaseUrl,
    serviceRoleKey,
  };
}
