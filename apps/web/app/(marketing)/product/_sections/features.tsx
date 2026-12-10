import { Eyebrow } from "./primitives";

const FEATURES = [
  {
    title: "Capture anything",
    body: "Links, photos, notes, code repositories, videos, documents, and voice memos — the raw material of your life, in one inbox.",
  },
  {
    title: "AI drafting",
    body: "Raw input becomes a structured post — not a dead bookmark. Every capture lands in your private catalog; edit or delete anything, and nothing is shared until you choose.",
  },
  {
    title: "Your catalog",
    body: "Your whole library in one place, from first capture to finished entry — a growing map of your context, searchable and yours.",
  },
  {
    title: "Nothing gets lost",
    body: "Your catalog shows each capture in flight — pending, processing, done — so nothing gets lost on the way in.",
  },
  {
    title: "Explore",
    body: "Explore everything by theme, category, and the focus areas it belongs to — related entries group themselves so the collection stays legible as it grows.",
  },
  {
    title: "Your data, your terms",
    body: "Originals stay private and you can export everything you've put in. No third-party ads, no cross-app tracking.",
  },
] as const;

export function Features() {
  return (
    <section className="border-t border-[var(--color-rule)] py-16 lg:py-24">
      <div className="hairline-b flex flex-col gap-2 pb-4 sm:flex-row sm:items-end sm:justify-between sm:gap-4">
        <h2 className="font-display text-[clamp(1.75rem,3.5vw,2.75rem)] leading-none tracking-[-0.01em] text-[var(--color-ink)]">
          What&apos;s inside
        </h2>
        <Eyebrow>Six things it does well</Eyebrow>
      </div>

      {/* Hairline grid: a rule-colored track shows through a 1px gap between
          opaque cells, so separators are clean at any column count without
          per-cell nth-child border math. */}
      <div className="mt-8 grid grid-cols-1 gap-px border border-[var(--color-rule)] bg-[var(--color-rule)] sm:grid-cols-2 lg:grid-cols-3">
        {FEATURES.map((feature, i) => (
          <article key={feature.title} className="bg-[var(--color-paper)] p-7">
            <p className="font-mono text-[10px] uppercase tracking-[0.2em] text-[var(--color-accent)] nums-oldstyle">
              {String(i + 1).padStart(2, "0")}
            </p>
            <h3 className="mt-4 font-display text-[24px] leading-tight tracking-[-0.01em] text-[var(--color-ink)]">
              {feature.title}
            </h3>
            <p className="mt-3 text-[14px] leading-relaxed text-pretty text-[var(--fg-muted)]">
              {feature.body}
            </p>
          </article>
        ))}
      </div>
    </section>
  );
}
