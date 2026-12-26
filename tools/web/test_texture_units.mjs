// Checks the web build within the texture limits of WebGL on Apple devices
// (Safari, and Chrome on Macs and phones): 16 texture units per shader, 32 in
// all. Linux and Windows browsers report 32 for both, so a clash that turns the
// grass white on a Mac never shows there unless the limits are faked, as here.
// Drives in daylight, at night and in the wet cockpit. Fails
// on any draw WebGL refuses for sharing a unit, or any shader drawn with that
// reads more than 16 textures. Godot also builds a variant of each material with
// every kind of light on, which it never draws here; those only log an error on
// Apple, so they're listed but don't fail the test.
//
//   tools/build_web.sh
//   python3 tools/web/serve.py build/web 8060 &
//   node tools/web/test_texture_units.mjs [http://localhost:8060]
import { chromium } from 'playwright';

const site = process.argv[2] || 'http://localhost:8060';
const PER_SHADER = 16;
const COMBINED = 32;
let failures = 0;
const check = (ok, what) => { console.log((ok ? 'PASS  ' : 'FAIL  ') + what); if (!ok) failures++; };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const browser = await chromium.launch({ headless: false, channel: 'chrome', args: ['--ozone-platform=wayland', '--mute-audio'] });

async function drive(label) {
	const rain = label === 'rain';
	const context = await browser.newContext({ viewport: { width: 1600, height: 900 } });
	const page = await context.newPage();
	// Runs before the page's own WebGL shim, which then sees these limits.
	await page.addInitScript(({ perShader, combined }) => {
		const SAMPLERS = new Set([0x8B5E, 0x8B5F, 0x8B60, 0x8B62, 0x8DC1, 0x8DC4, 0x8DC5, 0x8DCA, 0x8DCB, 0x8DCC, 0x8DCF, 0x8DD2, 0x8DD3, 0x8DD4, 0x8DD7]);
		const P = WebGL2RenderingContext.prototype;
		const getParameter = P.getParameter;
		P.getParameter = function (p) {
			if (p === this.MAX_TEXTURE_IMAGE_UNITS || p === this.MAX_VERTEX_TEXTURE_IMAGE_UNITS) return perShader;
			if (p === this.MAX_COMBINED_TEXTURE_IMAGE_UNITS) return combined;
			return getParameter.call(this, p);
		};
		window.__units = { programs: 0, over: [], unused: [], drops: false, spray: false, falling: false, cockpitLinks: 0 };
		const wet = new WeakMap();
		const counts = new WeakMap();
		const drawn = new WeakSet();
		let current = null;
		const use = P.useProgram;
		P.useProgram = function (program) { current = program; return use.call(this, program); };
		for (const name of ['drawElements', 'drawArrays', 'drawElementsInstanced', 'drawArraysInstanced', 'drawRangeElements']) {
			const draw = P[name];
			P[name] = function () {
				// Count the actual drive separately from the hidden warm-up.
				if (window.__driving && wet.has(current)) window.__units[wet.get(current)] = true;
				if (current && !drawn.has(current)) {
					drawn.add(current);
					const c = counts.get(current);
					if (c && c.n > perShader) window.__units.over.push(c.n + ': ' + c.names);
				}
				return draw.apply(this, arguments);
			};
		}
		const link = P.linkProgram;
		P.linkProgram = function (program) {
			const result = link.call(this, program);
			if (window.__switching) window.__units.cockpitLinks++;
			const n = this.getProgramParameter(program, this.ACTIVE_UNIFORMS) || 0;
			const names = [];
			for (let i = 0; i < n; i++) {
				const u = this.getActiveUniform(program, i);
				if (u?.name.endsWith('m_eye_speed')) wet.set(program, 'falling');
				if (u?.name.endsWith('m_cycle')) wet.set(program, 'drops');
				if (u?.name.includes('m_contacts[')) wet.set(program, 'spray');
				if (u && SAMPLERS.has(u.type)) for (let k = 0; k < u.size; k++) names.push(u.name);
			}
			window.__units.programs++;
			counts.set(program, { n: names.length, names: names.join(' ') });
			if (names.length > perShader) window.__units.unused.push(names.length);
			return result;
		};
	}, { perShader: PER_SHADER, combined: COMBINED });
	const refused = [];
	const broken = [];
	page.on('console', (m) => {
		const text = m.text();
		if (/same sampler location|share a sampler/i.test(text)) refused.push(text);
		// A shader that doesn't compile leaves its surface the background colour too.
		if (/SHADER ERROR|shader compilation failed|Failed to (compile|link)|Program linking failed/i.test(text)) broken.push(text.split('\n')[0]);
	});
	await page.goto(`${site}/?touch=0${rain ? '&RAIN=1' : ''}`);
	await page.waitForFunction(() => window.phoneRacer && window.phoneRacer.gameReady, null, { timeout: 180000 });
	await sleep(2500);
	const next = async () => { await page.mouse.click(1414, 822); await sleep(2500); };
	await next(); // to the track screen
	await next(); // to the mode screen
	if (label === 'night') {
		// L steps the lighting from any row: day, golden hour, night.
		for (let i = 0; i < 2; i++) { await page.keyboard.press('l'); await sleep(400); }
	}
	await next(); // start
	await page.waitForFunction(() => window.phoneRacer.menuScreen === '', null, { timeout: 120000 });
	await sleep(1500);
	if (rain) await page.evaluate(() => { window.__driving = true; });
	await page.keyboard.down('ArrowUp');
	await sleep(3000);
	if (rain) {
		// Dynamic chase → chase → far chase → hood → cockpit.
		await page.evaluate(() => { window.__switching = true; });
		for (let i = 0; i < 4; i++) { await page.keyboard.press('c'); await sleep(400); }
		await page.evaluate(() => { window.__switching = false; });
	}
	await sleep(3000);
	await page.keyboard.up('ArrowUp');
	await sleep(1000);
	const units = await page.evaluate(() => window.__units);
	if (process.env.SHOT) await page.screenshot({ path: `${process.env.SHOT}_${label}.png` });
	if (rain) check(units.drops && units.spray && units.falling, 'rain: drew falling water, wet windshield and tire spray while driving');
	if (rain) check(units.cockpitLinks === 0, 'rain: no new shader links on the first cockpit switch');
	check(units.programs > 50, `${label}: ${units.programs} shaders built`);
	check(refused.length === 0, `${label}: no draws refused for sharing a texture unit` + (refused.length ? ` (${refused[0]})` : ''));
	check(broken.length === 0, `${label}: every shader compiles` + (broken.length ? ` (${broken[0]})` : ''));
	check(units.over.length === 0, `${label}: no shader drawn with reads more than ${PER_SHADER} textures` + (units.over.length ? ` (${units.over[0]})` : ''));
	console.log(`      ${units.unused.length} built but over the limit (fine only if never drawn)`);
	await context.close();
}

await drive('day');
await drive('night');
await drive('rain');
await browser.close();
console.log(failures ? `${failures} failed` : 'all passed');
process.exit(failures ? 1 : 0);
