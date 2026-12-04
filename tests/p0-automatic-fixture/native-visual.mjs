import {chromium} from 'playwright';
import chromiumBinary from '../../tmp/p0/native/node_modules/@sparticuz/chromium/build/index.js';
import fs from 'node:fs/promises';
import assert from 'node:assert/strict';
const browser=await chromium.launch({executablePath:await chromiumBinary.executablePath(),args:chromiumBinary.args,headless:true});
try{
 const css=await fs.readFile('dist/client/assets/'+(await fs.readdir('dist/client/assets')).find(x=>x.endsWith('.css')),'utf8');
 const js=await fs.readFile('tmp/p0/native-visual.js','utf8');
 const page=await browser.newPage({viewport:{width:1280,height:850}});
 await page.route('http**/*',r=>r.abort());
 await page.setContent('<html><body><div id="root"></div></body></html>');await page.addStyleTag({content:css}); await page.addScriptTag({content:js});
 const cards=page.locator('[data-timeline-entry="appointment"]');await cards.first().waitFor();assert.equal(await cards.count(),3);
 const heights=await cards.evaluateAll(es=>es.map(e=>({label:e.getAttribute('aria-label'),height:e.getBoundingClientRect().height,top:e.getBoundingClientRect().top})));
 console.log(heights); assert.ok(heights[0].height>heights[1].height&&heights[1].height>heights[2].height);assert.ok(heights.every(e=>e.label.includes('Atendimento conjunto')));
 await cards.nth(1).click();assert.equal(await page.getByTestId('opened').textContent(),'Serviço B');
 await page.screenshot({path:'tmp/p0/native-visual-desktop.png'});
 const mobile=await browser.newPage({viewport:{width:390,height:844},isMobile:true,hasTouch:true});await mobile.route('http**/*',r=>r.abort());await mobile.setContent('<html><head><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><div id="root"></div></body></html>');await mobile.addStyleTag({content:css});await mobile.addScriptTag({content:js});
 await mobile.locator('[data-timeline-entry="appointment"]').first().waitFor();await mobile.getByRole('button',{name:/Bea QA/}).click();const beaCard=mobile.locator('[data-timeline-entry="appointment"]');await beaCard.first().waitFor();assert.equal(await beaCard.count(),1);assert.ok((await beaCard.first().getAttribute('aria-label')).includes('Serviço B'));await mobile.screenshot({path:'tmp/p0/native-visual-mobile.png'});
 console.log('PASS desktop and mobile browser component smoke, synthetic native PG rows');
}finally{await browser.close();}
