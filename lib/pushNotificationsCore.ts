export type OrderPushPayload = {
  title: string;
  body: string;
  url: string;
  tag: string;
};

const LIVE_STAFF_ORIGIN = "https://members.bestgymsmalta.com";
const LIVE_DATABASE_URL = "https://jsuolemirhivqhjbjetv.supabase.co";

type PushUrlEnvironment = {
  SUPABASE_URL?: string;
  NEXT_PUBLIC_SUPABASE_URL?: string;
};

// A push subscription belongs to the origin that enrolled the browser, not
// necessarily our current deployment. Always point LIVE database notifications
// at the permanent domain, including subscriptions enrolled on old previews.
// Match the server client's database precedence; TEST/local notifications keep
// their own originating deployment and must never navigate to the LIVE inbox.
export function resolveStaffPushUrl(path: string, env: PushUrlEnvironment): string {
  const database = env.SUPABASE_URL || env.NEXT_PUBLIC_SUPABASE_URL;
  if (database !== LIVE_DATABASE_URL) return path;
  const url = new URL(path, LIVE_STAFF_ORIGIN);
  if (url.origin !== LIVE_STAFF_ORIGIN) throw new Error("Invalid staff push destination.");
  return url.href;
}

export function buildOrderPushPayload(input: {
  orderType: "sundries" | "bar";
  orderId: string;
  gymName: string;
  staffName: string;
  itemCount: number;
}): OrderPushPayload {
  const title =
    input.orderType === "bar" ? "New Bar List" : "New Sundries Order";
  const count = Math.max(0, Number(input.itemCount) || 0);
  const itemWord = count === 1 ? "item" : "items";

  return {
    title,
    body: `${input.gymName} · ${input.staffName} · ${count} ${itemWord}`,
    url: `/staff/${input.orderType === "bar" ? "bar" : "sundries"}?order=${encodeURIComponent(
      input.orderId
    )}`,
    tag: `bgm-order-${input.orderId}`,
  };
}

export function resolveVapidConfig(env: {
  BGM_VAPID_PUBLIC_KEY?: string;
  BGM_VAPID_PRIVATE_KEY?: string;
  BGM_VAPID_SUBJECT?: string;
}) {
  const publicKey = String(env.BGM_VAPID_PUBLIC_KEY || "").trim();
  const privateKey = String(env.BGM_VAPID_PRIVATE_KEY || "").trim();
  const subject = String(env.BGM_VAPID_SUBJECT || "").trim();

  if (!publicKey || !privateKey || !subject) return null;

  return { publicKey, privateKey, subject };
}
