// The start experiment as a real visitor meets it: who is put in it, what each variant shows,
// and what is counted. The export is served from disk as sidlakkoju.github.io and GoatCounter
// is intercepted, so nothing leaves this computer. It races, so it needs a GPU.
// node tools/web/test_experiment.mjs [build/web]
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { chromium } from 'playwright';

const dir = process.argv[2] || 'build/web';
const types = { html: 'text/html', js: 'text/javascript', wasm: 'application/wasm', png: 'image/png', ttf: 'font/ttf' };
const chrome = 'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36';
const desk = { viewport: { width: 960, height: 540 }, userAgent: `Mozilla/5.0 (X11; Linux x86_64) ${chrome}` };
const phone = {
	viewport: { width: 750, height: 340 }, isMobile: true, hasTouch: true,
	userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1',
};
const inApp = { ...phone, userAgent: phone.userAgent.replace(/Version.*/, 'Mobile/22F76 Instagram 380.0.0.28.109') };
const browser = await chromium.launch({
	channel: 'chrome',
	// Every real address fails, so a request the test forgot can't get out.
	args: ['--mute-audio', '--host-resolver-rules=MAP * 127.0.0.1:9',
		...(process.platform === 'linux' ? ['--use-angle=vulkan', '--enable-features=Vulkan', '--ignore-gpu-blocklist'] : [])],
});

async function visit(name, options, { random = 0, query = '', stored = {}, hero = '' }, drive) {
	const context = await browser.newContext({ ...options, serviceWorkers: 'block' });
	const sent = [], errors = [];
	await context.route('**/*', (route) => {
		const url = new URL(route.request().url());
		if (url.hostname.endsWith('goatcounter.com')) {
			sent.push(url.searchParams.get('p'));
			return route.fulfill({ status: 200, body: '' });
		}
		const file = join(dir, url.pathname.replace('/roadster-racing/play/', '') || 'index.html');
		if (url.hostname !== 'sidlakkoju.github.io' || !existsSync(file)) return route.abort();
		return route.fulfill({ status: 200, contentType: types[file.split('.').pop()] || 'application/octet-stream', body: readFileSync(file) });
	});
	await context.addInitScript(({ random, stored, hero }) => {
		Object.defineProperty(Navigator.prototype, 'webdriver', { get: () => false });
		for (const key in stored) localStorage.setItem(key, stored[key]);
		if (hero) sessionStorage.setItem('rr-exp-hero', hero);
		Math.random = () => random;
	}, { random, stored, hero });
	const page = await context.newPage();
	// Playwright can't serve worklets from disk, and sound doesn't matter here.
	page.on('pageerror', (error) => { if (!/worklet module/.test(error.message)) errors.push(error.message); });
	await page.goto('https://sidlakkoju.github.io/roadster-racing/play/' + query);
	await page.waitForFunction(() => window.phoneRacer.gameReady, null, { timeout: 60000 });
	await drive(page);
	// Counts leave one every 300 ms.
	await page.waitForTimeout(3500);
	assert.deepEqual(errors, [], name);
	const left = await page.evaluate(() => localStorage.getItem('rr-exp-start'));
	await context.close();
	console.log(`${name.padEnd(28)} ${sent.slice(1).join(' ') || '(nothing)'}`);
	return { sent, left };
}

const menu = (page) => page.waitForFunction(() => window.phoneRacer.menuScreen === 'car');
const grid = (page) => page.waitForFunction(() => performance.getEntriesByName('phone-racer-race').length > 0, null, { timeout: 60000 });
const has = ({ sent }, ...events) => { for (const event of events) assert.ok(sent.includes(event), `${event} in ${sent}`); };
const lacks = ({ sent }, pattern) => assert.ok(!sent.some((event) => pattern.test(event)), `${pattern} not in ${sent}`);

const visits = [
	async () => {
		const a = await visit('desktop, menu (a)', desk, { random: 0.1, hero: 'b' }, menu);
		has(a, 'play-online-start', 'exp-start-a');
		lacks(a, /race|drove|driving/);
		assert.equal(a.left, 'a', 'still in the experiment until they play');
	},
	async () => {
		const b = await visit('desktop, race (b)', desk, { random: 0.9, hero: 'a' }, async (page) => {
			await grid(page);
			assert.ok(await page.evaluate(() => document.activeElement.id === 'canvas'), 'the keys reach the game');
			await page.keyboard.down('w');
			await page.waitForTimeout(16000);
			await page.keyboard.up('w');
			await page.keyboard.press('w');
		});
		has(b, 'exp-start-b', 'race-start', 'exp-start-b-race', 'exp-hero-a-race', 'driving-15s', 'exp-start-b-drove', 'exp-hero-a-drove');
		assert.equal(b.left, 'done');
	},
	async () => {
		const b = await visit('Safari phone, race (b)', phone, { random: 0.9 }, async (page) => {
			assert.equal(await page.locator('#ready #go').isVisible(), true, 'Tap to drive still asks for tilt');
			await page.locator('#ready #go').tap();
			await grid(page);
			assert.equal(await page.locator('#loading').isVisible(), false);
		});
		has(b, 'exp-start-b');
		lacks(b, /race-start|exp-start-b-race/);
		assert.equal(b.left, 'b', 'a race nobody drove is not a race');
	},
	async () => {
		const back = await visit('played before', desk, { random: 0.9, stored: { 'rr-exp-start': 'done' } }, menu);
		lacks(back, /exp-/);
		const app = await visit('Instagram', inApp, { random: 0.9 }, grid);
		lacks(app, /exp-/);
	},
	async () => {
		const shown = await visit('?exp=start-b', desk, { query: '?exp=start-b' }, grid);
		assert.deepEqual(shown.sent, [], 'a preview is never counted');
		const off = await visit('?nogc=1', desk, { random: 0.9, query: '?nogc=1' }, menu);
		assert.deepEqual(off.sent, []);
		assert.equal(off.left, null);
	},
];
try {
	await Promise.all(visits.map((run) => run()));
	console.log('PASS  The start experiment shows and counts each variant, and leaves everyone else out');
	process.exit(0);
} finally {
	await browser.close();
}
