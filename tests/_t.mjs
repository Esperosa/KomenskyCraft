import { chromium } from 'playwright-core';
const b = await chromium.launch({ executablePath: 'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe' });
const p = await (await b.newContext({ viewport: { width: 390, height: 844 }, hasTouch: true })).newPage();
await p.goto('http://127.0.0.1:8099/'); await p.waitForTimeout(1500);
console.log(await p.evaluate(() => ({ sy: scrollY, bt: document.body.scrollTop, de: document.documentElement.scrollTop, bar: document.querySelector('.bar').getBoundingClientRect().toJSON(), bh: document.body.getBoundingClientRect().height, ih: innerHeight })));
await b.close();
