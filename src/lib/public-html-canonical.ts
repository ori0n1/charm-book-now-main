import { CANONICAL_ORIGIN } from "./app-brand";
import { isExcludedFromSearchIndex } from "./qa-public-visibility";

const PUBLIC_STATIC_PAGES = new Set([
  "/", "/blog", "/contacto", "/privacidade", "/cookies", "/termos",
  "/rgpd", "/politica-cancelamento", "/politica-reembolso",
  "/software-saloes-beleza", "/software-barbearias", "/software-estetica",
]);

export function getPublicHtmlCanonical(request: Request, response: Response): string | null {
  if (!response.ok || !["GET", "HEAD"].includes(request.method)
      || !(response.headers.get("content-type") ?? "").includes("text/html")) return null;

  const { pathname } = new URL(request.url);
  const path = pathname.replace(/\/+$/, "") || "/";
  if (PUBLIC_STATIC_PAGES.has(path)) return `${CANONICAL_ORIGIN}${path}`;
  if (/^\/blog\/[a-z0-9][a-z0-9-]*$/.test(path)) return `${CANONICAL_ORIGIN}${path}`;

  if (path.startsWith("/s/")) {
    let slug: string;
    try {
      slug = decodeURIComponent(path.slice(3)).trim().toLowerCase();
    } catch {
      return null;
    }
    if (/^[a-z0-9][a-z0-9-]*$/.test(slug) && !isExcludedFromSearchIndex({ slug })) {
      return `${CANONICAL_ORIGIN}/s/${slug}`;
    }
  }
  return null;
}
