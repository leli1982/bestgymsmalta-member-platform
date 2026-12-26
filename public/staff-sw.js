const CACHE_NAME = "bgm-staff-shell-v7";
const AUTH_CACHE_NAME = "bgm-staff-auth-v1";
const BAR_API_CACHE_NAME = "bgm-staff-bar-api-v1";
const AUTH_TTL_MS = 24 * 60 * 60 * 1000;
const STAFF_ROUTES = [
  "/staff",
  "/staff/offline",
  "/staff/members/enroll",
  "/staff/bar",
  "/staff-manifest.webmanifest",
  "/bgm-logo.png",
];

const authRequest = () => new Request(new URL("/api/system/auth", self.location.origin).href, { method: "GET" });

async function clearCachedAuth() {
  const cache = await caches.open(AUTH_CACHE_NAME);
  await cache.delete(authRequest());
}

async function cacheAuthPayload(payload, response) {
  if (!response.ok || !payload?.authenticated || !payload?.user || payload.user.isSuperAdmin || payload.user.role === "super_admin") {
    await clearCachedAuth();
    return;
  }
  const headers = new Headers(response.headers);
  headers.set("x-bgm-cached-at", String(Date.now()));
  const cached = new Response(JSON.stringify(payload), {
    status: 200,
    headers,
  });
  const cache = await caches.open(AUTH_CACHE_NAME);
  await cache.put(authRequest(), cached);
}

async function getCachedAuth() {
  const cache = await caches.open(AUTH_CACHE_NAME);
  const cached = await cache.match(authRequest());
  if (!cached) return null;
  const cachedAt = Number(cached.headers.get("x-bgm-cached-at") || 0);
  if (!cachedAt || Date.now() - cachedAt > AUTH_TTL_MS) {
    await cache.delete(authRequest());
    return null;
  }
  return cached;
}

async function networkFirstApi(request) {
  const cache = await caches.open(BAR_API_CACHE_NAME);
  try {
    const response = await fetch(request);
    if (response.ok) await cache.put(request, response.clone());
    return response;
  } catch {
    return (await cache.match(request)) || Response.error();
  }
}

self.addEventListener("install", (event) => {
  event.waitUntil(
    caches.open(CACHE_NAME).then((cache) => cache.addAll(STAFF_ROUTES)).catch(() => undefined)
  );
  self.skipWaiting();
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches.keys().then((keys) =>
      Promise.all(keys.filter((key) => key.startsWith("bgm-staff-") && ![CACHE_NAME, AUTH_CACHE_NAME, BAR_API_CACHE_NAME].includes(key)).map((key) => caches.delete(key)))
    )
  );
  self.clients.claim();
});

self.addEventListener("push", (event) => {
  let payload = {
    title: "BestGymsMalta",
    body: "You have a new notification.",
    url: "/staff",
    tag: "bgm-notification",
  };

  try {
    if (event.data) payload = { ...payload, ...event.data.json() };
  } catch {
    if (event.data) payload.body = event.data.text();
  }

  event.waitUntil(
    self.registration.showNotification(payload.title, {
      body: payload.body,
      icon: "/bgm-logo.png",
      badge: "/bgm-logo.png",
      tag: payload.tag,
      data: { url: payload.url || "/staff" },
      renotify: true,
    })
  );
});

// Production notifications may be received by a worker originally installed
// on a deployment alias. Explicit canonical URLs must open a new window when
// no window on the destination origin is visible to this worker.
self.addEventListener("notificationclick", (event) => {
  event.notification.close();
  const canonicalOrigin = "https://members.bestgymsmalta.com";
  let targetUrl = new URL("/staff", self.location.origin);
  try {
    const requested = new URL(event.notification.data?.url || "/staff", self.location.origin);
    if (requested.origin === self.location.origin || requested.origin === canonicalOrigin) targetUrl = requested;
  } catch { /* malformed destinations fall back to the staff home */ }

  event.waitUntil((async () => {
    const windowClients = await clients.matchAll({ type: "window", includeUncontrolled: true });
    const exact = windowClients.find(client => client.url === targetUrl.href && "focus" in client);
    if (exact) return exact.focus();
    for (const client of windowClients) {
      if (!("focus" in client) || !("navigate" in client)) continue;
      try {
        if (new URL(client.url).origin !== targetUrl.origin) continue;
        const navigated = await client.navigate(targetUrl.href);
        if (navigated) return navigated.focus();
      } catch { /* open a new window if navigation fails */ }
    }
    return clients.openWindow ? clients.openWindow(targetUrl.href) : undefined;
  })());
});

self.addEventListener("fetch", (event) => {
  const request = event.request;
  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;

  if (url.pathname === "/api/system/auth") {
    if (request.method === "GET") {
      event.respondWith((async () => {
        try {
          const response = await fetch(request);
          const payload = await response.clone().json().catch(() => null);
          await cacheAuthPayload(payload, response);
          return response;
        } catch {
          return (await getCachedAuth()) || Response.error();
        }
      })());
      return;
    }

    if (request.method === "DELETE") {
      event.respondWith((async () => {
        await clearCachedAuth();
        return fetch(request);
      })());
      return;
    }

    if (request.method === "POST") {
      event.respondWith((async () => {
        const response = await fetch(request);
        const payload = await response.clone().json().catch(() => null);
        await cacheAuthPayload(payload, response);
        return response;
      })());
      return;
    }
  }

  if (request.method !== "GET") return;

  if (
    url.pathname === "/api/gyms" ||
    url.pathname === "/api/system/bar/catalog" ||
    url.pathname === "/api/system/bar/today"
  ) {
    event.respondWith(networkFirstApi(request));
    return;
  }

  if (url.pathname.startsWith("/api/")) return;

  // Renew is an online operation. Bypass stale HTTP navigation responses
  // and retry a transient not-found once, as a manual refresh would do.
  // Never save a failed renewal document to the offline shell.
  if (request.mode === "navigate" &&
      url.pathname === "/staff/members/enroll" &&
      url.searchParams.get("kind") === "renewal") {
    event.respondWith((async () => {
      try {
        let response = await fetch(request, { cache: "no-store" });
        if (response.status === 404) {
          response = await fetch(request, { cache: "reload" });
        }
        // Renewal pages can contain a member number in the URL. Keep the
        // existing generic offline shell rather than caching this deep link.
        return response;
      } catch {
        const shell = await caches.match("/staff/members/enroll");
        if (shell?.ok) return shell;
        const offline = await caches.match("/staff/offline");
        return offline?.ok ? offline : Response.error();
      }
    })());
    return;
  }

  if (request.mode === "navigate" && url.pathname.startsWith("/staff")) {
    event.respondWith(
      fetch(request)
        .then((response) => {
          const copy = response.clone();
          caches.open(CACHE_NAME).then((cache) => cache.put(request, copy));
          return response;
        })
        .catch(async () => {
          return (
            (await caches.match(request)) ||
            (await caches.match(url.pathname)) ||
            (await caches.match("/staff/offline")) ||
            Response.error()
          );
        })
    );
    return;
  }

  if (
    url.pathname.startsWith("/_next/static/") ||
    url.pathname.startsWith("/icons/") ||
    url.pathname === "/staff-manifest.webmanifest" ||
    url.pathname === "/bgm-logo.png"
  ) {
    event.respondWith(
      caches.match(request).then((cached) => {
        if (cached) return cached;
        return fetch(request).then((response) => {
          const copy = response.clone();
          caches.open(CACHE_NAME).then((cache) => cache.put(request, copy));
          return response;
        });
      })
    );
  }
});
