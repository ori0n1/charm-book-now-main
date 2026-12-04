import {readFileSync} from "node:fs";
import {test} from "node:test";
import assert from "node:assert/strict";
import {assertSafeWranglerConfiguration, assertWranglerStagingInvocation} from "../scripts/lib/cloudflare-staging-guard.mjs";
const cfg = JSON.parse(readFileSync(new URL("../wrangler.jsonc",import.meta.url),"utf8"));
const validate = config => assertSafeWranglerConfiguration({configText:JSON.stringify(config)});
test("staging requires its own hook and retains the root production hook",()=>{
  const result=validate(cfg);
  assert.equal(result.workerName,"tanstack-start-app-staging");
  assert.equal(result.routes,0);
  assert.equal(result.crons,0);
});
for(const [name,mutate,code] of [
  ["missing explicit staging hook",c=>delete c.env.staging.build,"MISSING_BUILD_GUARD"],
  ["wrong staging hook",c=>c.env.staging.build.command=c.build.command,"MISSING_BUILD_GUARD"],
  ["changed production hook",c=>c.build.command=c.env.staging.build.command,"MISSING_PRODUCTION_BUILD_GUARD"],
  ["wrong worker",c=>c.env.staging.name="tanstack-start-app","INVALID_STAGING_CONFIG"],
  ["nonempty route",c=>c.env.staging.routes=["example.com/*"],"STAGING_BINDINGS"],
  ["nonempty cron",c=>c.env.staging.triggers.crons=["* * * * *"],"STAGING_BINDINGS"],
  ["live Stripe",c=>c.env.staging.vars.STRIPE_ENV="live","STAGING_SERVICE_MISMATCH"],
  ["wrong database",c=>c.env.staging.vars.VITE_SUPABASE_PROJECT_ID="wrong","STAGING_SERVICE_MISMATCH"],
]) test(name,()=>{const c=structuredClone(cfg);mutate(c);assert.throws(()=>validate(c),{code});});
test("deployment invocation requires explicit staging target",()=>{
  assert.equal(assertWranglerStagingInvocation(["deploy","--env","staging","--name","tanstack-start-app-staging"]).workerName,"tanstack-start-app-staging");
  assert.throws(()=>assertWranglerStagingInvocation(["deploy","--env","production","--name","tanstack-start-app"]),{code:"WRONG_ENVIRONMENT"});
});
