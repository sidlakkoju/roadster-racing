// A first visit in Instagram's iPhone browser, which never turns to landscape and may never
// answer the motion prompt: from loading to driving without a tap on anything.
// node tools/web/test_inapp.mjs [http://localhost:8060] [software]
// "software" is for CI, which has no GPU: compiling the race's shaders takes minutes there,
// so it stops once the page has loaded and asked for the race.
import assert from 'node:assert/strict';
import { chromium } from 'playwright';

const site = process.argv[2] || 'http://localhost:8060';
const software = process.argv[3] === 'software';
const width = 390, height = 664;
const browser = await chromium.launch({
	channel: 'chrome',
	args: ['--mute-audio', ...(software ? ['--enable-unsafe-swiftshader', '--use-angle=swiftshader']
		: process.platform === 'linux' ? ['--use-angle=vulkan', '--enable-features=Vulkan', '--ignore-gpu-blocklist'] : [])],
});
try {
	// Drawn in software on CI, so at its smallest there.
	const page = await browser.newPage({
		viewport: { width, height }, deviceScaleFactor: software ? 1 : 3, isMobile: true, hasTouch: true,
		userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/22F76 Instagram 380.0.0.28.109',
	});
	const requests = [], packs = [];
	page.on('request', (request) => { if (/goatcounter/.test(request.url())) requests.push(request.url()); });
	page.on('request', (request) => { const core = request.url().match(/\/index(?:\.mobile)?(?:\.[0-9a-f]{16})?(\.pck(?:\.gz\.bin)?)$/); if (core) packs.push(core[1]); });
	const failed = new Promise((_, reject) => {
		page.on('pageerror', reject);
		page.on('crash', () => reject(new Error('The page crashed')));
		page.on('console', (message) => { if (/SCRIPT ERROR:|\[panic |Aborted\(/i.test(message.text())) reject(new Error(message.text())); });
	});
	await page.addInitScript(() => {
		DeviceOrientationEvent.requestPermission = () => new Promise(() => {});
		// iOS gives pages in other apps no service worker, so the game downloads without one.
		delete Navigator.prototype.serviceWorker;
		window.events = [];
		addEventListener('DOMContentLoaded', () => { window.phoneRacer.count = (event) => window.events.push(event); });
	});
	const run = async () => {
		await page.goto(site + '/?touch=1');
		assert.equal(await page.locator('#inapp').isVisible(), true, 'the hint to open a real browser');
		assert.equal(await page.locator('#homehint').isVisible(), false, 'no Add to Home Screen in an app');
		const reached = software ? 'phone-racer-menu' : 'phone-racer-race';
		await page.waitForFunction((mark) => performance.getEntriesByName(mark).length > 0, reached, { timeout: software ? 180000 : 60000 });
		assert.equal(await page.evaluate(() => 'serviceWorker' in navigator), false);
		assert.deepEqual(packs, ['.pck.gz.bin'], 'the page unpacks the smaller copy of the core pack itself');
		const seen = await page.evaluate(() => {
			const canvas = document.getElementById('canvas');
			const box = Element.prototype.getBoundingClientRect.call(canvas);
			return {
				sideways: window.phoneRacer.sideways, wide: canvas.width > canvas.height, box: [box.x, box.y, box.width, box.height].map(Math.round),
				covered: ['loading', 'ready', 'failed', 'busy'].filter((id) => !document.getElementById(id).hidden),
				rotate: getComputedStyle(document.getElementById('rotate')).display, started: window.events.includes('race-start'),
			};
		});
		// The loading screen stays up until the grid, and never gives way to "Tap to drive".
		assert.deepEqual(seen, { sideways: true, wide: true, box: [0, 0, width, height], covered: software ? ['loading'] : [], rotate: 'none', started: false });
		if (software) {
			assert.deepEqual(requests, [], 'a local visit is never counted');
			console.log('PASS  Instagram on an upright iPhone loaded and asked for a race without a tap');
			return;
		}
		// Hold the throttle: the right of the turned picture is the bottom of the page.
		const cdp = await page.context().newCDPSession(page);
		await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x: width * 0.5, y: height * 0.85, id: 1 }] });
		await page.waitForFunction(() => window.events.includes('race-start'));
		const events = await page.evaluate(() => window.events);
		for (const event of ['engine-loaded', 'play-online-start', 'race-start', 'sideways-play', 'steer-thumbs']) assert.ok(events.includes(event), event);
		assert.deepEqual(requests, [], 'a local visit is never counted');
		const ms = await page.evaluate(() => performance.getEntriesByName('phone-racer-race')[0].startTime);
		console.log(`PASS  Instagram on an upright iPhone raced without a tap, ${(ms / 1000).toFixed(1)} s after opening`);
	};
	await Promise.race([run(), failed]);
	process.exit(0);
} finally {
	await browser.close();
}
