// Local-only browser regression. Supply CHROMIUM_MODULE for an available Chromium binary package
// or CHROMIUM_EXECUTABLE for a local installation; no dependencies downloaded.
import { chromium } from 'playwright';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import { spawn } from 'node:child_process';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
const output = resolve('artifacts/segment-preview');
await fs.mkdir(output, { recursive: true });
const origin = 'http://127.0.0.1:4196';
const config = { ...process.env, VITE_SUPABASE_URL:'http://127.0.0.1:56399',VITE_SUPABASE_PUBLISHABLE_KEY:'synthetic-public-test-key',STRIPE_ENV:'sandbox' };
const server = spawn(process.execPath,['node_modules/vite/bin/vite.js','dev','--host','127.0.0.1','--port','4196','--strictPort'],{env:config,stdio:['ignore','pipe','pipe']});
let log = '';
server.stdout.on('data', b => {log += b.toString()});server.stderr.on('data', b => {log += b.toString()});
let browser;
const pages = [
  ['/software-saloes-beleza','Atenda os seus clientes.','/blog/organizar-estudio-beleza-com-tecnologia'],
  ['/software-barbearias','Mais cortes na cadeira.','/blog/calcular-comissao-salao-beleza'],
  ['/software-estetica','Proteja o tempo de cada tratamento.','/blog/politica-cancelamento-salao-beleza'],
];
try {
  let response;
  for(let i=0;i<60;i++){try{response=await fetch(origin+pages[0][0]);break;}catch{}await new Promise(r=>setTimeout(r,500));}
  assert.equal(response?.status,200,log.slice(-2000));
  let launchOptions = {headless:true};
  if(process.env.CHROMIUM_MODULE){const pkg=(await import(pathToFileURL(resolve(process.env.CHROMIUM_MODULE)))).default;launchOptions={...launchOptions,executablePath:await pkg.executablePath(),args:pkg.args}}
  else if(process.env.CHROMIUM_EXECUTABLE)launchOptions.executablePath=process.env.CHROMIUM_EXECUTABLE;
  browser=await chromium.launch(launchOptions);
  for(const [kind,viewport] of [['desktop',{width:1440,height:1000}],['mobile',{width:390,height:844}]]){
    const page=await browser.newPage({viewport,deviceScaleFactor:1,isMobile:kind==='mobile',hasTouch:kind==='mobile'});
    await page.addInitScript(()=>{ localStorage.setItem('lumiere.cookies.preferences', JSON.stringify({essential:true,analytics:false,marketing:false,savedAt:new Date().toISOString()})); });
    const errors=[];
    page.on('pageerror',e=>errors.push(e.message));
    await page.route('**/*',route=>{const u=route.request().url();return u.startsWith(origin+'/')?route.continue():route.abort()});
    for(const [path,heading,article] of pages){
      const res=await page.goto(origin+path,{waitUntil:'domcontentloaded',timeout:45000});
      assert.equal(res.status(),200,path);
      assert.equal(await page.locator('h1').count(),1,path);
      assert.ok((await page.locator('h1').innerText()).includes(heading),path);
      assert.equal(await page.locator('link[rel=canonical]').getAttribute('href'),'https://bellza.pt'+path);
      assert.ok((await page.locator('meta[name=description]').getAttribute('content')).length>80,path);
      const ctas=page.getByRole('link',{name:'Experimentar 14 dias grátis',exact:true});
      assert.ok(await ctas.count()>=2,path);
      for(const a of await ctas.all())assert.equal(new URL(await a.getAttribute('href'),origin).pathname,'/signup',path);
      assert.equal(await page.locator('a[href="'+article+'"]').count(),1,path);
      await page.locator('img[src*="agenda-960.webp"]').first().waitFor({state:'visible'});
      await page.locator('img[src*="agenda-960.webp"]').first().evaluate(img=>img.decode());
      assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),path+' overflow');
      await page.screenshot({path:output+'/'+path.slice(1)+'-'+kind+'.png', fullPage:true});
      console.log(kind,path,'PASS render, canonical, all trial CTAs, article link, screenshot, no horizontal overflow');
      // Exercise an actual link in the browser (first article per segment), not just its href.
      await Promise.all([page.waitForURL('**'+article,{waitUntil:'domcontentloaded',timeout:45000}),page.locator('a[href="'+article+'"]').click()]);
      await page.locator('a[href="'+path+'"]').first().waitFor({state:'attached'});
      assert.ok(await page.locator('a[href="'+path+'"]').count()>=1,'Missing return link '+article);
      console.log(kind,article,'PASS linked route returns to segment');
    }
    await page.goto(origin+pages[0][0],{waitUntil:'domcontentloaded'});
    await Promise.all([page.waitForURL('**/signup',{waitUntil:'domcontentloaded',timeout:45000}),page.getByRole('link',{name:'Experimentar 14 dias grátis',exact:true}).first().click()]);
    assert.equal(new URL(page.url()).pathname,'/signup');
    console.log(kind,'PASS CTA reaches signup (no user created)');
    assert.deepEqual(errors,[],kind+' page errors');
    await page.close();
  }
  for(const path of ['/', '/blog']){
    const html=await (await fetch(origin+path)).text();
    for(const [segment] of pages) assert.ok(html.includes('href="'+segment+'"'),path+' missing '+segment);
  }
  const sitemap=await (await fetch(origin+'/sitemap.xml')).text();
  for(const [path] of pages) assert.ok(sitemap.includes('<loc>https://bellza.pt'+path+'</loc>'),path+' sitemap');
  console.log('PASS actual SSR home/blog discovery and sitemap entries; no signup form submitted.');
} finally {
  if(browser) await browser.close();
  server.kill('SIGTERM');
  await fs.writeFile(output+'/preview-server.log',log);
}
