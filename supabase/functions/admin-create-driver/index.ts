import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function normalizeIndianMobile(value: unknown) {
  const digits = String(value ?? "").replace(/\D/g, "");
  if (digits.length === 10) return "+91" + digits;
  if (digits.length === 12 && digits.startsWith("91")) return "+" + digits;
  throw new Error("Valid 10 digit Indian mobile number is required.");
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  try {
    const url = Deno.env.get("SUPABASE_URL");
    const publishableKeys = JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") ?? "{}");
    const publishableKey = publishableKeys.default ?? Deno.env.get("SUPABASE_ANON_KEY");
    const secretKeys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}");
    const secretKey = secretKeys.default ?? Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!url || !publishableKey || !secretKey) {
      return json({ error: "Supabase function keys are not configured." }, 500);
    }

    const authHeader = req.headers.get("Authorization") ?? "";
    const token = authHeader.replace(/^Bearer\s+/i, "");
    if (!token || token === authHeader) return json({ error: "Admin login required." }, 401);

    const userClient = createClient(url, publishableKey, {
      auth: { persistSession: false, autoRefreshToken: false },
      global: { headers: { Authorization: `Bearer ${token}` } },
    });
    const { data: authData, error: authError } = await userClient.auth.getUser(token);
    if (authError || !authData.user || authData.user.app_metadata?.role !== "admin") {
      return json({ error: "Only an authenticated admin can add drivers." }, 403);
    }

    const admin = createClient(url, secretKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    const body = await req.json();
    const fullName = String(body.full_name ?? "").trim();
    const mobile = normalizeIndianMobile(body.mobile);
    if (!fullName) return json({ error: "Driver name is required." }, 400);
    const initialPassword = String(body.initial_password ?? "");
    if (initialPassword.length < 8) return json({ error: "Initial password must contain at least 8 characters." }, 400);

    const { data: existing } = await admin.from("profiles")
      .select("user_id")
      .or(`mobile.eq.${mobile},mobile.eq.${mobile.slice(-10)}`)
      .maybeSingle();
    if (existing) return json({ error: "This mobile number is already registered as a driver." }, 409);

    const loginEmail = "driver" + mobile.replace(/\D/g, "") + "@bowt-login.com";
    const { data: created, error: createError } = await admin.auth.admin.createUser({
      email: loginEmail,
      email_confirm: true,
      password: initialPassword,
      app_metadata: { role: "driver" },
      user_metadata: { full_name: fullName, mobile },
    });
    if (createError || !created.user) {
      return json({ error: createError?.message ?? "Could not create driver login." }, 400);
    }

    const profile = {
      user_id: created.user.id,
      full_name: fullName,
      mobile,
      alternate_mobile: body.alternate_mobile ? String(body.alternate_mobile).trim() : null,
      address: body.address ? String(body.address).trim() : null,
      driving_license_number: body.driving_license_number ? String(body.driving_license_number).trim() : null,
      driving_license_expiry: body.driving_license_expiry || null,
      joining_date: body.joining_date || null,
      pay_basis: body.pay_basis === "fixed_salary" ? "fixed_salary" : "booking",
      monthly_salary: Number(body.monthly_salary ?? 0),
      daily_allowance: Number(body.daily_allowance ?? 300),
      notes: body.notes ? String(body.notes).trim() : null,
      role: "driver",
      is_active: true,
    };
    const { error: profileError } = await admin.from("profiles").insert(profile);
    if (profileError) {
      await admin.auth.admin.deleteUser(created.user.id);
      return json({ error: "Driver profile save failed: " + profileError.message }, 400);
    }

    return json({
      success: true,
      driver: { user_id: created.user.id, full_name: fullName, mobile },
      login_id: mobile,
      next_step: "Driver can sign in immediately using mobile number and the initial password. Driver should change the password after first login.",
    }, 201);
  } catch (error) {
    return json({ error: error instanceof Error ? error.message : "Unexpected error." }, 400);
  }
});
