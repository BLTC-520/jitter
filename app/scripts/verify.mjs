import { chromium } from "playwright-core";
import { mkdir } from "node:fs/promises";

const out = new URL("../.verify/", import.meta.url);
await mkdir(out, { recursive: true });

const browser = await chromium.launch({
  executablePath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
  headless: true,
});
const page = await browser.newPage({ viewport: { width: 1440, height: 920 } });
const errors = [];
page.on("pageerror", (e) => errors.push(String(e)));
page.on("console", (m) => {
  if (m.type() === "error") errors.push(m.text());
});

await page.goto("http://localhost:5173/", { waitUntil: "networkidle" });
await page.getByTestId("receipt").waitFor();

const shot = async (name) => {
  await page.screenshot({ path: new URL(`${name}.png`, out).pathname, fullPage: true });
};

await shot("01-commit");

const reason = await page.getByTestId("slot-reason").textContent();
const slotText = await page.getByTestId("execution-slot").textContent();
const hasSpinner = /pending|spinner|loading…/i.test(await page.locator("body").innerText());

await page.getByTestId("searcher-toggle").click();
await page.getByTestId("searcher-compare").waitFor();
const asyncVal = await page.getByTestId("searcher-async").textContent();
await shot("02-searcher");

await page.getByTestId("beat-reveal").click();
await page.waitForTimeout(1400);
await shot("03-reveal");
const revealedSlot = await page.getByTestId("execution-slot").textContent();

await page.getByTestId("beat-settle").click();
await page.getByTestId("band").waitFor();
await shot("04-settle");

await page.getByTestId("beat-campaign").click();
await page.getByTestId("pnl-jitter").waitFor();
const jitter = await page.getByTestId("pnl-jitter").textContent();
const baseline = await page.getByTestId("pnl-baseline").textContent();
await shot("05-campaign");

await page.getByTestId("mode-live").click();
await page.getByTestId("commit-input").fill("0x3c8a1f7e9b2d4a60e1c59f08d7a4b2e6c0d13a9f5e8b7412a6c3d0e9f1b25704");
await page.getByRole("button", { name: "Read chain" }).click();
await page.waitForTimeout(400);
const liveErr = await page.getByRole("alert").textContent().catch(() => "");
await shot("06-live-error");

await page.setViewportSize({ width: 390, height: 844 });
await page.getByTestId("mode-replay").click();
await page.getByTestId("beat-commit").click();
await shot("07-mobile-commit");

await browser.close();

const report = {
  errors,
  reason,
  slotText,
  hasSpinner,
  asyncVal,
  revealedSlot,
  jitter,
  baseline,
  liveErr,
};
console.log(JSON.stringify(report, null, 2));
