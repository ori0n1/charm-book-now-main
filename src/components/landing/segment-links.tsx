import { ArrowRight } from "lucide-react";
import { SEGMENT_GROWTH, type SegmentGrowth } from "@/lib/segment-growth";

/** Visible, crawlable discovery links. Used on home, blog, and related articles. */
export function SegmentLinks({ segments = SEGMENT_GROWTH, label = "Escolha o seu espaço" }: { segments?: readonly SegmentGrowth[]; label?: string }) {
  if (!segments.length) return null;
  return (
    <section aria-label={label} className="mx-auto max-w-7xl px-4 py-10 sm:px-6 sm:py-14">
      <p className="public-section-label">A Bellza para o seu negócio</p>
      <h2 className="mt-2 text-2xl font-semibold tracking-tight sm:text-3xl">{label}</h2>
      <div className={"mt-5 grid gap-4 " + (segments.length === 1 ? "" : "md:grid-cols-3")}>
        {segments.map((segment) => (
          <a href={segment.path} key={segment.path} className="public-card block p-5 transition hover:border-accent/70">
            <div className="flex items-center justify-between gap-3">
              <h3 className="font-semibold tracking-tight">{segment.nav}</h3>
              <ArrowRight className="size-4 shrink-0 text-accent" aria-hidden="true" />
            </div>
            <p className="mt-2 text-sm leading-relaxed text-muted-foreground">{segment.description}</p>
          </a>
        ))}
      </div>
    </section>
  );
}
