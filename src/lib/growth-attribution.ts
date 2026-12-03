// Marketing labels only; not an identity or an authorization input.
export type Campaign = { utm_source: string; utm_campaign: string; utm_medium?: string; utm_content?: string };
const key = "bellza.growth.attribution.v1";
const prefsKey = "lumiere.cookies.preferences";
const clean = (value: unknown): string | undefined => typeof value === "string" && /^[a-z0-9][a-z0-9._-]{0,79}$/i.test(value) ? value.toLowerCase() : undefined;
export function normalizeCampaign(value: unknown): Campaign | undefined {
  if (!value || typeof value !== "object") return undefined;
  const v = value as Record<string, unknown>;
  const utm_source = clean(v.utm_source), utm_campaign = clean(v.utm_campaign);
  if (!utm_source || !utm_campaign) return undefined;
  const utm_medium = clean(v.utm_medium), utm_content = clean(v.utm_content);
  return { utm_source, utm_campaign, ...(utm_medium ? {utm_medium} : {}), ...(utm_content ? {utm_content} : {}) };
}
export function captureCampaign(search = typeof window === "undefined" ? "" : window.location.search, storage = typeof window === "undefined" ? undefined : window.localStorage, now = Date.now()): Campaign | undefined {
  try {
    if (!storage) return undefined;
    if (JSON.parse(storage.getItem(prefsKey) || "null")?.marketing !== true) { storage.removeItem(key); return undefined; }
    const old = JSON.parse(storage.getItem(key) || "null");
    if (old && now >= old.at && now - old.at < 30*86400000) {
      const saved = normalizeCampaign(old.campaign);
      if (saved) return saved;
    }
    const campaign = normalizeCampaign(Object.fromEntries(new URLSearchParams(search)));
    if (campaign) storage.setItem(key, JSON.stringify({at:now,campaign}));
    else storage.removeItem(key);
    return campaign;
  } catch { return undefined; }
}
export function readCampaign(): Campaign | undefined {
  try { return captureCampaign(); } catch { return undefined; }
}
export function clearCampaign() {
  try { window.localStorage.removeItem(key); } catch { /* no storage */ }
}
