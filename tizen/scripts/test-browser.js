const { chromium } = require("/tmp/pw/node_modules/playwright-core");
const fs = require("fs");
const path = require("path");

const BASE = process.env.APP_URL || "http://127.0.0.1:8765/app/index.html";
const OUT = process.env.SHOT_DIR || "/tmp/pluuu-tizen-shots";

async function shot(page, name) {
  fs.mkdirSync(OUT, { recursive: true });
  await page.screenshot({ path: path.join(OUT, name + ".png") });
}

async function press(page, key, times = 1) {
  for (let i = 0; i < times; i++) {
    await page.keyboard.press(key);
    await page.waitForTimeout(60);
  }
}

async function focusedText(page) {
  return page.evaluate(() => {
    const node = document.querySelector(".focused");
    return node ? (node.textContent || "").trim() : "";
  });
}

(async () => {
  const browser = await chromium.launch({
    executablePath: "/usr/bin/google-chrome",
    headless: true,
    args: ["--autoplay-policy=no-user-gesture-required"]
  });
  const page = await browser.newPage({ viewport: { width: 1920, height: 1080 } });
  const errors = [];
  page.on("pageerror", (err) => errors.push(String(err)));

  await page.goto(BASE, { waitUntil: "domcontentloaded" });
  await page.evaluate(() => localStorage.clear());
  await page.reload({ waitUntil: "domcontentloaded" });
  await page.waitForTimeout(300);
  await shot(page, "01-login");
  if (!(await page.textContent("body")).includes("Pluuu Player")) throw new Error("Login missing");

  // Keyboard + arrow navigation on the login form.
  await press(page, "Enter");
  await page.waitForSelector("#keyboard");
  await shot(page, "02-keyboard");
  await press(page, "ArrowRight", 3);
  await press(page, "ArrowDown");
  const kbFocus = await focusedText(page);
  if (!kbFocus) throw new Error("Keyboard focus missing");
  await page.keyboard.press("Backspace");
  await page.waitForTimeout(200);
  if (await page.$("#keyboard")) throw new Error("Back did not close keyboard");

  await page.evaluate(() => {
    const app = window.PluuuApp;
    app.state.login.address = "https://demo.jellyfin.org/stable";
    app.state.login.user = "demo";
    app.state.login.password = "";
  });
  await page.click("text=Server verbinden");
  await page.waitForSelector("text=Verbunden mit", { timeout: 20000 });
  await shot(page, "03-connected");
  const qc = await page.$(".qc-code");
  console.log("QuickConnect visible:", !!qc);

  await page.click("text=Anmelden");
  await page.waitForFunction(() => document.body.innerText.includes("Mediathek") && document.querySelector(".row-item, .shelf"), { timeout: 45000 });
  await page.waitForTimeout(1000);
  await shot(page, "04-home");
  const home = await page.textContent("body");
  if (!/Mediathek/.test(home)) throw new Error("Home tabs missing");

  await press(page, "ArrowDown", 2);
  await press(page, "ArrowRight", 2);
  const homeFocus = await focusedText(page);
  if (!homeFocus) throw new Error("Home D-pad focus missing");
  await shot(page, "05-home-focus");

  await page.click("text=Mediathek");
  await page.waitForSelector("text=Filme", { timeout: 10000 });
  await shot(page, "06-libraries");
  await page.click("text=Filme");
  await page.waitForSelector(".row-item", { timeout: 20000 });
  await page.waitForTimeout(1500);
  await shot(page, "07-movies");
  await press(page, "ArrowRight");
  await press(page, "Enter");
  await page.waitForFunction(() => /Abspielen|Fortsetzen/.test(document.body.innerText), { timeout: 20000 });
  await page.waitForTimeout(1200);
  await shot(page, "08-detail");

  const playLabel = await page.evaluate(() => {
    const btn = Array.from(document.querySelectorAll("button")).find((b) => /Abspielen|Fortsetzen/.test(b.textContent));
    return btn ? btn.textContent : "";
  });
  if (playLabel) {
    await page.click(`text=${playLabel}`);
    await page.waitForTimeout(4000);
    await shot(page, "08b-player");
    const playing = await page.evaluate(() => document.body.classList.contains("playing"));
    console.log("Player opened:", playing);
    await page.keyboard.press("Backspace");
    await page.waitForTimeout(500);
  }

  await page.click("text=Suche");
  await page.waitForSelector("text=Titel suchen", { timeout: 10000 });
  await page.evaluate(() => {
    window.PluuuApp.state.search.term = "caminandes";
  });
  await page.evaluate(async () => {
    const items = await window.PluuuApp.state.client.search("caminandes");
    window.PluuuApp.state.search.results = items;
    window.PluuuApp.state.view = "search";
    window.PluuuApp.render();
  });
  await page.waitForTimeout(500);
  await shot(page, "09-search");
  const searchHits = await page.$$(".row-item");
  console.log("Search hits:", searchHits.length);

  await page.click("text=Einstellungen");
  await page.waitForSelector("text=Tonsprache", { timeout: 10000 });
  await shot(page, "10-settings");
  if (!(await page.textContent("body")).includes("Deutsch")) throw new Error("German audio default missing");

  // Series path
  await page.click("text=Mediathek");
  await page.waitForSelector("text=Serien", { timeout: 10000 });
  const seriesBtn = await page.$("text=Serien");
  if (seriesBtn) {
    await seriesBtn.click();
    await page.waitForSelector(".row-item", { timeout: 20000 });
    await shot(page, "11-series");
    await page.click(".row-item");
    await page.waitForSelector(".list-item", { timeout: 20000 });
    await page.waitForTimeout(800);
    await shot(page, "12-series-detail");
  }

  await browser.close();
  const realErrors = errors.filter((e) => !/webapis|WEBAPIS/.test(e));
  if (realErrors.length) {
    console.error("Page errors:", realErrors);
    process.exit(2);
  }
  console.log("OK screenshots in", OUT);
})().catch((err) => {
  console.error(err);
  process.exit(1);
});
