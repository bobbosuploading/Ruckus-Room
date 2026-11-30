const { chromium } = require('playwright');
const path = require('path');
const fs = require('fs');
(async () => {
  const dir = process.argv[2];
  const jobs = JSON.parse(fs.readFileSync(path.join(dir, 'jobs.json')));
  const browser = await chromium.launch();
  for (const j of jobs) {
    const page = await browser.newPage({ viewport: { width: j.w, height: j.h }, deviceScaleFactor: 1 });
    await page.goto('file://' + path.join(dir, j.name + '.html'));
    await page.waitForTimeout(150);
    await page.screenshot({ path: path.join(dir, j.name + '.png'), omitBackground: j.transparent, clip: { x: 0, y: 0, width: j.w, height: j.h } });
    await page.close();
  }
  await browser.close();
})();
