# kupa-wine

ניהול מכירה קהילתית של מיץ ענבים שטיינברג. ממשק עברי RTL עם Bootstrap.

## Build
```sh
npm ci
npm run build
npm test
```
Cloudflare Pages: build command `npm run build`, output directory `public`.
Set server-only environment variables `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`. Never use a Service Role key. The frontend does not contain the project key. The Pages Functions API proxies only named kupa_wine resources and RPCs, with an HttpOnly session cookie. Configure existing Supabase Auth manager credentials before use.

The SQL in db/01.sql through db/04.sql was applied to the existing project in that order. Do NOT reapply to that project. The system is not yet published. No actual Excel orders were imported; tests used rolled-back synthetic data.

The import screen maps the two grape-juice products and flags/skips rows containing unmapped products rather than silently importing incomplete orders. Review those before operational use. Supplier cost and carton sizes are intentionally unspecified. Never embed project credentials in public browser assets.

Known incompleteness: UI needs end-to-end testing against the actual Cloudflare deployment; detailed inventory reconciliation across mixed units and full operational Excel/PDF acceptance tests remain. PDF is browser print-to-PDF. Data entry and import are not a substitute for accounting reconciliation. No actual customer data included in repository.
