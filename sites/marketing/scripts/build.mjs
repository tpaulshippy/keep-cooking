import { readFileSync, existsSync, mkdirSync, cpSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const pub = join(root, "public");
const dist = join(root, "dist");
const failures = [];
const check = (name, cond) => {
  console.log(`${cond ? "PASS" : "FAIL"}  ${name}`);
  if (!cond) failures.push(name);
};

const index = readFileSync(join(pub, "index.html"), "utf8");

// Required sections (issue #29 scope)
for (const s of ["tour", "how", "free", "get", "faq", "contact"]) {
  check(`section #${s} present`, index.includes(`id="${s}"`));
}
check("hero section present", index.includes('class="hero"') && index.includes('id="hero-title"'));
// Feature tour coverage: clip/cook/organize/shop/plan/sync
for (const w of ["Clip anything", "Cook hands-free", "Plan the week", "Shop &amp; pantry", "Organize your way", "Sync &amp; share"]) {
  check(`tour card "${w}"`, index.includes(w));
}
// Copy accuracy vs README: free/MIT, no invented pricing (the single
// allowlisted Paprika migration hook lives in the free section)
check("no invented pricing", !/\$\d+\.\d+|\/mo|per month/i.test(index.replace("Paprika 4 Premium ($14.99/yr)", "")));
check("exactly one Paprika mention", (index.match(/paprika/gi) || []).length === 1);
check("MIT mentioned", index.includes("MIT"));
check("GitHub link", index.includes("https://github.com/tpaulshippy/keep-cooking"));
check("/app CTA link", index.includes('href="/app"'));
check("native apps marked coming soon", index.includes("coming soon"));
check("no store links implying availability", !/testflight|play\.google/i.test(index));
check("privacy stub linked", index.includes("/privacy.html"));
check("JSON-LD SoftwareApplication", index.includes("SoftwareApplication"));
check("OG tags", index.includes("og:image") && index.includes("og-image.png")
  && index.includes("og:image:width") && index.includes("og:image:height"));
// og-image.png is a committed render of og-image.svg (12/2026: the PNG went
// stale across the rebrand and X unfurled the old artwork). It must match the
// og:image:width/height tags — parsed from the PNG IHDR, no deps. Regen after
// any SVG change: cairosvg svg2png at 1200x630 (ImageMagick's internal SVG
// renderer drops the gradient — do not use it).
{
  const png = readFileSync(join(pub, "og-image.png"));
  const isPng = png.subarray(0, 8).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]));
  const w = isPng ? png.readUInt32BE(16) : 0;
  const h = isPng ? png.readUInt32BE(20) : 0;
  check("og-image.png is 1200x630 per OG tags", w === 1200 && h === 630);
}
// Dark mode: prefers-color-scheme block present, eyebrow tuned in both modes
const css = readFileSync(join(pub, "styles.css"), "utf8");
check("dark mode block present", css.includes("@media (prefers-color-scheme: dark)"));
check("eyebrow color in light mode", /\.eyebrow\s*\{[^}]*color:\s*#9a3412/.test(css));
const darkBlock = css.slice(css.indexOf("@media (prefers-color-scheme: dark)"));
check("eyebrow color in dark mode", /\.eyebrow\s*\{[^}]*color:\s*#[0-9a-f]{6}/i.test(darkBlock));
check("alt text on all images", !/<img\b(?![^>]*\salt=)/.test(index)
  && !/<img\b(?![^>]*\salt=)/.test(readFileSync(join(pub, "privacy.html"), "utf8"))
  && !/<img\b(?![^>]*\salt=)/.test(readFileSync(join(pub, "support.html"), "utf8")));
check("no heavy client JS (only nav.js)", !/react|vue|next|alpine|jquery/i.test(index));
// Path-collision: no /api or /app files of our own (real isolation is
// separate hosting — API Worker routes + /app project — plus this absence)
check("no api dir in public", !existsSync(join(pub, "api")));
check("no app dir in public", !existsSync(join(pub, "app")));
// Theme-aware screenshots: every <img src> and <source srcset> must resolve
for (const m of index.matchAll(/<img\b[^>]*\ssrc="([^"]+)"/g)) {
  const src = m[1];
  if (src.startsWith("/")) {
    check(`img resolves: ${src}`, existsSync(join(pub, src.slice(1))));
  }
}
for (const m of index.matchAll(/<source\b[^>]*\ssrcset="([^"]+)"/g)) {
  const src = m[1];
  if (src.startsWith("/")) {
    check(`source resolves: ${src}`, existsSync(join(pub, src.slice(1))));
  }
}
// Light/dark screenshot pairs per screen (fresh iOS captures, 640px JPEG)
for (const s of ["recipes", "clip", "plan", "shop"]) {
  check(`screenshot pair ${s} light+dark`, existsSync(join(pub, `img/${s}-light.jpg`)) && existsSync(join(pub, `img/${s}-dark.jpg`)));
}
check("no legacy single-theme screenshots", !existsSync(join(pub, "img/recipes.jpg")) && !existsSync(join(pub, "img/clip.jpg")) && !existsSync(join(pub, "img/plan.jpg")) && !existsSync(join(pub, "img/shop.jpg")));
for (const f of ["index.html", "privacy.html", "support.html", "styles.css", "nav.js", "favicon.svg", "og-image.svg", "og-image.png", "robots.txt", "sitemap.xml", "llms.txt", "_headers",
  "img/recipes-light.jpg", "img/recipes-dark.jpg", "img/clip-light.jpg", "img/clip-dark.jpg", "img/plan-light.jpg", "img/plan-dark.jpg", "img/shop-light.jpg", "img/shop-dark.jpg"]) {
  check(`asset ${f} exists`, existsSync(join(pub, f)));
}
// LLM discovery: well-known files resolve, JSON parses, Link relations present.
for (const f of [".well-known/api-catalog", ".well-known/agent.json"]) {
  check(`asset ${f} exists`, existsSync(join(pub, f)));
}
function readOpt(rel) {
  try {
    return readFileSync(join(pub, rel), "utf8");
  } catch {
    check(`asset ${rel} exists`, false);
    return null;
  }
}
{
  const catalog = readOpt(".well-known/api-catalog");
  if (catalog !== null) {
    try {
      JSON.parse(catalog);
      check("api-catalog is JSON", true);
    } catch { check("api-catalog is JSON", false); }
  }
}
{
  const agent = readOpt(".well-known/agent.json");
  if (agent !== null) {
    try {
      const card = JSON.parse(agent);
      check("agent.json points at api", typeof card?.interfaces?.rest?.base === "string" && card.interfaces.rest.base.includes("/api"));
    } catch { check("agent.json points at api", false); }
  }
}
{
  const llms = readOpt("llms.txt");
  if (llms !== null) {
    check("llms.txt has H1 + Base URL + OpenAPI link", llms.startsWith("# ") && llms.includes("Base URL:") && llms.includes("/openapi.json"));
  }
}
{
  const headers = readOpt("_headers");
  if (headers !== null) {
    check("_headers advertises llms.txt + api-catalog", headers.includes('rel="describedby"') && headers.includes('rel="api-catalog"'));
  }
}

// Build: clear dist/ first (no stale files), then copy public/ -> dist/
rmSync(dist, { recursive: true, force: true });
mkdirSync(dist, { recursive: true });
cpSync(pub, dist, { recursive: true });
// NOTE: Pages _routes.json only controls Functions invocation — it cannot
// reserve /api/* or /app/* served by other services. Kept as a harmless
// hint; real isolation is separate Worker routes + no /api /app files above.
writeFileSync(join(dist, "_routes.json"), JSON.stringify({
  version: 1,
  include: ["/*"],
  exclude: ["/api/*", "/app/*"],
}, null, 2) + "\n");
console.log("dist/ rebuilt from public/ (stale files cleared)");

if (failures.length) {
  console.error(`\n${failures.length} check(s) failed`);
  process.exit(1);
}
console.log("\nAll marketing checks green.");
