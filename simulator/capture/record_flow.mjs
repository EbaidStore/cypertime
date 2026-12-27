import puppeteer from 'puppeteer-core'
import fs from 'fs'
const DIR='/downloads/shots/vid4'
const sleep=ms=>new Promise(r=>setTimeout(r,ms))
fs.rmSync(DIR,{recursive:true,force:true}); fs.mkdirSync(DIR,{recursive:true})
const b=await puppeteer.launch({executablePath:'/usr/bin/google-chrome',headless:'new',args:['--no-sandbox','--disable-dev-shm-usage','--disable-gpu','--allow-file-access-from-files']})
const p=await b.newPage(); await p.setViewport({width:820,height:844,deviceScaleFactor:1})
const T0=Date.now(); const mark=m=>console.log(((Date.now()-T0)/1000).toFixed(1)+'s '+m)
await p.goto('file:///downloads/shots/wrapper.html',{waitUntil:'load',timeout:15000})
await sleep(2500)
const app=p.frames().find(f=>f.url().includes('5080'))
let frame=0
async function shot(n=1,gap=750){
  for(let i=0;i<n;i++){ await p.screenshot({path:`${DIR}/${String(frame).padStart(3,'0')}.jpg`,type:'jpeg',quality:90}); frame++; await sleep(gap) }
}
const clickText=t=>app.evaluate(tt=>{const e=[...document.querySelectorAll('button,a')].find(x=>(x.textContent||'').trim().includes(tt));if(e){e.click();return true}return false},t)
const clickSel=(s,i=0)=>app.evaluate((ss,ii)=>{const l=[...document.querySelectorAll(ss)].filter(e=>e.getBoundingClientRect().width>0);const e=l[ii];if(e){e.click();return (e.textContent||'').trim().slice(0,30)}return null},s,i)
try{ await app.click('button.btn.primary') }catch(e){ mark('login btn '+e.message) }
await sleep(2200); mark('logged in')
await shot(3,700)
mark('sheet: '+await clickText('ابدأ جلسة')); await sleep(1000); await shot(3,700)
mark('confirm: '+await clickSel('.modal .btn.primary')); await sleep(1500); await shot(7,850)
mark('drawer: '+await clickText('إضافة / قفل')); await sleep(1500); await shot(3,700)
mark('drink: '+await clickSel('.menu-card',0)); await sleep(1200); await shot(4,750)
mark('lock: '+await clickText('اقفل الدراع')); await sleep(1200); await shot(4,750)
mark('invoice: '+await clickSel('.drawer-foot .btn.primary')); await sleep(1800); await shot(6,850)
mark('frames '+frame)
await b.close()
