const { chromium } = require('playwright');
const path = require('path');
(async () => {
  const dir = process.argv[2];
  const scale = Number(process.argv[3] || 1);
  const names = process.argv.slice(4);
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 2600, height: 1000 }, deviceScaleFactor: scale });
  for (const n of names) {
    await page.goto('file://' + path.join(dir, n + '.html'));
    await page.waitForTimeout(300);
    await page.screenshot({ path: path.join(dir, n + '.png'), fullPage: true });
  }
  await browser.close();
})();
