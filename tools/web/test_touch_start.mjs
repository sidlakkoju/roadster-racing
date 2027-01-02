// Run against tools/web/serve.py after building the web export.
// node tools/web/test_touch_start.mjs [http://localhost:8060]
import assert from 'node:assert/strict';
import { webkit } from 'playwright';

const site = process.argv[2] || 'http://localhost:8060';
const browser = await webkit.launch();
const errors = [];

async function launch(guard, early) {
	const page = await browser.newPage({
		viewport: { width: 852, height: 336 }, deviceScaleFactor: 3, isMobile: true, hasTouch: true,
	});
	let navigations = 0;
	let warmups = 0;
	page.on('framenavigated', (frame) => { if (frame === page.mainFrame()) navigations++; });
	page.on('crash', () => errors.push('WebKit crashed'));
	page.on('pageerror', (err) => errors.push(err.message));
	page.on('console', (msg) => {
		if (msg.text().startsWith('Shader warm-up:')) warmups++;
		if (/SCRIPT ERROR|Parse Error|Invalid call|GL_OUT_OF_MEMORY|context lost/i.test(msg.text())) errors.push(msg.text());
	});
	// The first auto-landing used to compile both exhaust shaders mid-drive.
	// Track the actual WebGL programs so the route must exercise the jets.
	if (!early) await page.addInitScript(() => {
		const gl = WebGL2RenderingContext.prototype;
		const shaders = new WeakSet();
		const programs = new WeakSet();
		const state = window.landingTest = { driving: false, linked: 0, late: 0, used: false };
		const { shaderSource, attachShader, linkProgram, useProgram } = gl;
		gl.shaderSource = function (shader, source) {
			if (source.includes('m_turbulence')) shaders.add(shader);
			return shaderSource.call(this, shader, source);
		};
		gl.attachShader = function (program, shader) {
			if (shaders.has(shader)) programs.add(program);
			return attachShader.call(this, program, shader);
		};
		gl.linkProgram = function (program) {
			if (programs.has(program)) {
				state.linked++;
				if (state.driving) state.late++;
			}
			return linkProgram.call(this, program);
		};
		gl.useProgram = function (program) {
			if (state.driving && programs.has(program)) state.used = true;
			return useProgram.call(this, program);
		};
	});
	await page.goto(`${site}/?touch=1&pack=mobile&${early ? 'packs=hold&' : ''}GFX_GUARD=${guard}`);
	// Simulate an available sensor. Permission handling needs a real phone.
	if (early) {
		await page.evaluate(() => { window.phoneRacer.tilt.ok = true; });
		await page.locator('#tilt').tap();
	}
	await page.waitForFunction(() => window.phoneRacer.gameReady, null, { timeout: 120000 });
	if (!early) {
		await page.locator('#ready #go').tap();
		await page.evaluate(() => { window.phoneRacer.tilt.ok = true; });
	}
	// Both Track buttons must work even during the first background warm-up.
	if (early) await page.touchscreen.tap(441, 30);
	else await page.touchscreen.tap(760, 300);
	await page.waitForFunction(() => window.phoneRacer.menuScreen === 'track');
	const result = await page.evaluate(() => {
		const pr = window.phoneRacer;
		const canvas = document.querySelector('#canvas');
		return {
			ms: performance.getEntriesByName('phone-racer-menu')[0].startTime,
			canvas: [canvas.width, canvas.height], world: pr.world.split('x').map(Number),
			hidden: ['ready', 'loading', 'failed'].every((id) => document.getElementById(id).hidden),
			porsche: JSON.parse(pr.packState())['car-gt3rs'][2],
		};
	});
	console.log(`Guard ${guard}, menu at ${Math.round(result.ms)} ms, world ${result.world.join('x')}`);
	assert.equal(result.hidden, true);
	assert.equal(result.porsche, 'waiting');
	assert.deepEqual(result.canvas, [1704, 672]);
	const scale = guard ? 0.75 : 1;
	assert.deepEqual(result.world, result.canvas.map((n) => Math.round(n * scale)));
	if (!early) {
		// menuScreen changes before the sliding track rows accept taps.
		// Both visits need the transition, even when the models are warm.
		const waitForTrackList = () => page.evaluate(async () => {
			for (let i = 0; i < 24; i++) await new Promise(requestAnimationFrame);
		});
		await waitForTrackList();
		// Selecting the playground requests the detailed Porsche for its
		// parked lineup, then builds it once.
		for (let i = 0; i < 12; i++) {
			const playground = i % 2 === 0;
			await page.touchscreen.tap(130, playground ? 125 : 98);
			await page.waitForFunction((id) => window.phoneRacer.menuTrack === id,
				playground ? 'playground' : 'circuit');
			if (i === 0) {
				// A mounted pack can still be waiting for the startup pass.
				// The cover consumes taps until the playground pass finishes.
				if (warmups < 2) {
					await page.waitForEvent('console', {
						predicate: () => warmups >= 2, timeout: 120000,
					});
				}
				await page.locator('#busy').waitFor({ state: 'hidden' });
				assert.equal(await page.evaluate(() => JSON.parse(window.phoneRacer.packState())['car-gt3rs'][2]), 'mounted');
			}
		}
		assert.equal(await page.evaluate(() => JSON.parse(window.phoneRacer.packState()).extras[2]), 'waiting');
		await page.touchscreen.tap(375, 30);
		await page.waitForFunction(() => window.phoneRacer.menuScreen === 'car');
		console.log('Returned to Car after 12 track switches');

		await page.touchscreen.tap(441, 30);
		await page.waitForFunction(() => window.phoneRacer.menuScreen === 'track');
		await page.waitForFunction(() => window.phoneRacer.menuTrack === 'circuit');
		await waitForTrackList();
		await page.touchscreen.tap(130, 125);
		await page.waitForFunction(() => window.phoneRacer.menuTrack === 'playground');
		await page.touchscreen.tap(760, 300);
		await page.waitForFunction(() => window.phoneRacer.menuScreen === 'mode');
		await page.touchscreen.tap(760, 300);
		await page.waitForFunction(() => window.phoneRacer.menuScreen === '');
		await page.evaluate(() => { window.landingTest.driving = true; });
		// The Roadster spawns facing away from the circuit. Reverse straight
		// across the meadow, looking back toward the approaching raceway.
		await page.keyboard.down('q');
		await page.keyboard.down('s');
		await page.waitForFunction(() => window.landingTest.used, null, { timeout: 90000 });
		await page.waitForTimeout(3000);
		await page.keyboard.up('s');
		await page.keyboard.up('q');
		const landing = await page.evaluate(() => window.landingTest);
		assert.ok(landing.linked > 0);
		assert.equal(landing.late, 0);
		console.log('Reached the circuit with no new exhaust programs');
	}
	assert.equal(navigations, 1);
	assert.equal(await page.locator('#failed').isHidden(), true);
	assert.deepEqual(errors, []);
	await page.close();
}

try {
	await launch(0, false);
	await launch(4, true);
} finally {
	await browser.close();
}
