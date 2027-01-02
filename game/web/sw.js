// The web version's service worker (registered by shell.html), so a visit after the
// first loads the game from this device instead of downloading it again.
//
// tools/build_web.sh names the big files after their content (index.<hash>.pck,
// index.<hash>.wasm, racer_godot.<hash>.wasm...), so a name always means the same
// bytes: those come from the cache when it has them and are fetched and kept when
// it doesn't. Everything else (the page, the manifest, icons) goes to the network
// first, revalidating past the HTTP cache, so a new deploy shows on the next load;
// the cache only answers for those when the network can't.
//
// Keeping a hashed file drops the older copies of the same file (index.<old>.pck),
// so the cache holds one build. A core pack is kept with the list of its parts, so
// after a deploy only the parts that changed are downloaded (patchPack). Changing how this worker caches? Bump VERSION:
// the next activation deletes the caches of older versions.
const VERSION = 1;
const CACHE = 'phone-racer-v' + VERSION;
// Caches are per origin, and other projects may share this one (github.io): only
// touch our own.
const PREFIX = 'phone-racer-v';
const HASHED = /\.[0-9a-f]{16}\./;
// tools/web/hash_names.py writes gzip companions for just these boot files.
// Cache entries are still the original bytes at the original URLs, including v1 hits.
const BOOT = /\/(?:index\.[0-9a-f]{16}\.(?:side\.)?wasm|racer_godot\.[0-9a-f]{16}\.wasm|index\.(?:mobile\.)?[0-9a-f]{16}\.pck)$/;
// The core packs also get <pack>.parts.json: how their .gz.bin divides into parts
// that decompress on their own.
const CORE = /\/index\.(?:mobile\.)?[0-9a-f]{16}\.pck$/;
const PARTS = '.parts.json';
const GZIP_HEADER = 10; // bytes before the first part
const GZIP_END = 10; // after the last: an empty final block, the CRC and the size
const loading = new Map();

self.addEventListener('install', () => self.skipWaiting());

self.addEventListener('activate', (event) => {
	event.waitUntil((async () => {
		for (const name of await caches.keys()) {
			if (name.startsWith(PREFIX) && name !== CACHE) await caches.delete(name);
		}
		await self.clients.claim();
	})());
});

// index.<hash>.side.wasm -> index.side.wasm: the file a hashed name is a version of.
// A pack's part list belongs to the pack, so both go when a newer pack is kept.
function family(url) {
	const path = new URL(url).pathname.replace(/\.parts\.json$/, '');
	const slash = path.lastIndexOf('/') + 1;
	return path.slice(0, slash) + path.slice(slash).replace(HASHED, '.');
}

async function keep(cache, url, response) {
	try {
		await cache.put(url, response);
	} catch (e) {
		return false; // out of space, or the download broke off: the older copies stay
	}
	if (!HASHED.test(new URL(url).pathname)) return true;
	const mine = family(url);
	for (const old of await cache.keys()) {
		if (old.url !== url && HASHED.test(new URL(old.url).pathname) && family(old.url) === mine) await cache.delete(old);
	}
	return true;
}

// A part list with each part's place in the pack and in its .gz.bin. Throws on a bad one.
function readParts(text) {
	const list = JSON.parse(text);
	let at = 0, gz = GZIP_HEADER;
	const parts = list.parts.map(([size, packed, hash]) => {
		if (!Number.isSafeInteger(size) || size <= 0 || !Number.isSafeInteger(packed) || packed <= 0 || !/^[0-9a-f]{32}$/.test(hash)) throw new Error('Bad part list');
		return { at, end: at += size, gz, gzEnd: gz += packed, hash };
	});
	if (!parts.length || at !== list.size) throw new Error('Bad part list');
	return { size: at, gzSize: gz + GZIP_END, parts };
}

async function fetchParts(url) {
	const response = await fetch(url + PARTS, { cache: 'no-store', priority: 'low' });
	if (response.status !== 200) throw new Error('No part list');
	return response.text();
}

// Keeps a newly cached pack's part list for the next deploy. It is checked when used:
// without a good one, that deploy downloads the whole pack.
async function keepParts(cache, url, text) {
	try {
		await cache.put(url + PARTS, new Response(text || await fetchParts(url), { headers: { 'Content-Type': 'application/json' } }));
	} catch (e) { /* An older deployment, offline or out of space. */ }
}

// Builds a core pack from the parts it shares with the cached older version and the
// downloaded rest. Returns the Blob and its part list, or null when there is nothing
// to build on or too little is shared. Throws when anything doesn't check out.
async function patchPack(cache, url) {
	const urls = (await cache.keys()).map((request) => request.url);
	const older = urls.find((u) => u !== url && family(u) === family(url) && urls.includes(u + PARTS));
	if (!older) return null;
	new DecompressionStream('deflate-raw'); // throws where it isn't supported, before any request
	const had = readParts(await (await cache.match(older + PARTS, { ignoreVary: true })).text());
	const text = await fetchParts(url);
	const want = readParts(text);

	// Neighbouring changed parts share one request.
	const have = new Map(had.parts.map((part) => [part.hash, part]));
	const runs = [];
	const from = want.parts.map((part) => {
		if (have.has(part.hash)) return null;
		let run = runs[runs.length - 1];
		if (run && run.gzEnd === part.gz) Object.assign(run, { end: part.end, gzEnd: part.gzEnd });
		else runs.push(run = { ...part });
		return run;
	});
	if (runs.reduce((sum, run) => sum + run.gzEnd - run.gz, 0) > want.gzSize / 2) return null;

	const pack = await (await cache.match(older, { ignoreVary: true })).blob();
	if (pack.size !== had.size) throw new Error('The cached pack does not match its part list');
	const stop = new AbortController();
	async function download(run) {
		const range = run.gz + '-' + (run.gzEnd - 1);
		const response = await fetch(url + '.gz.bin', { cache: 'no-store', headers: { Range: 'bytes=' + range }, signal: stop.signal });
		// A server that ignores Range answers 200 with the whole file: leave it to bootFile.
		if (response.status !== 206 || response.headers.get('Content-Range') !== 'bytes ' + range + '/' + want.gzSize) throw new Error('No such range');
		const packed = await response.blob();
		// A part ends on a flush, not a final block: 03 00 is an empty one.
		const stream = new Blob([packed, new Uint8Array([3, 0])]).stream().pipeThrough(new DecompressionStream('deflate-raw'));
		return new Response(stream).blob();
	}
	const checked = [];
	async function check() {
		// One part in memory at a time, kept ones too: a damaged copy must not spread.
		for (const [i, part] of want.parts.entries()) {
			const run = from[i], old = have.get(part.hash);
			const blob = run ? (await run.raw).slice(part.at - run.at, part.end - run.at) : pack.slice(old.at, old.end);
			const sum = new Uint8Array(await crypto.subtle.digest('SHA-256', await blob.arrayBuffer()));
			if (stop.signal.aborted) return;
			if (Array.from(sum.subarray(0, 16), (b) => b.toString(16).padStart(2, '0')).join('') !== part.hash) throw new Error('Wrong part');
			checked.push(blob);
		}
	}
	try {
		for (const run of runs) run.raw = download(run);
		await Promise.all([check(), ...runs.map((run) => run.raw)]);
	} finally {
		stop.abort(); // after a failure, the other ranges are no use
	}
	const data = new Blob(checked);
	if (data.size !== want.size) throw new Error('Wrong pack size');
	return { data, parts: text };
}

// The page sees a boot file only once it is whole, so tell it how far the download is.
function counted(stream, report) {
	if (!stream || !report || typeof TransformStream !== 'function') return stream;
	let got = 0, told = 0;
	return stream.pipeThrough(new TransformStream({
		transform(chunk, controller) {
			got += chunk.byteLength;
			if (got - told >= 262144) report(told = got);
			controller.enqueue(chunk);
		},
	}));
}

// The file's bytes as { respond, parts }: a function making a Response of them, and
// the pack's part list if it was fetched on the way.
async function bootFile(cache, request, report) {
	const wasm = request.url.endsWith('.wasm');
	const valid = async (blob) => (await blob.slice(0, 4).text()) === (wasm ? '\0asm' : 'GDPC');
	let data, parts;
	// On a first visit the page may have stopped waiting for us and downloaded
	// the originals itself. Try that exact hash in the HTTP cache before asking
	// for any bytes. Older browsers can ignore an unknown Request option.
	try {
		const probe = new Request(request.url, { cache: 'only-if-cached', mode: 'same-origin', redirect: 'error' });
		if (probe.cache === 'only-if-cached') {
			const raw = await fetch(probe);
			if (raw.status === 200 && raw.url === request.url) {
				const blob = await raw.blob();
				if (await valid(blob)) data = blob;
			}
		}
	} catch (e) { /* A miss, an unreadable entry or no cache-only support. */ }
	if (!data && CORE.test(new URL(request.url).pathname)) {
		try {
			const patched = await patchPack(cache, request.url);
			if (patched && await valid(patched.data)) ({ data, parts } = patched);
		} catch (e) { /* Whatever went wrong, the whole file below doesn't depend on it. */ }
	}
	if (!data && typeof DecompressionStream === 'function') {
		try {
			const packed = await fetch(request.url + '.gz.bin', { cache: 'no-store' });
			if (packed.status === 200) {
				// Stream to a Blob so gzip verifies its trailer before the engine or
				// cache sees any bytes. A broken stream can then retry the original.
				const stream = counted(packed.body.pipeThrough(new DecompressionStream('gzip')), report);
				const blob = await new Response(stream).blob();
				if (await valid(blob)) data = blob;
			}
		} catch (e) { /* Older deployments and interrupted transfers use raw files. */ }
	}
	if (!data) {
		const raw = await fetch(request);
		if (raw.status !== 200) return { respond: () => raw.clone() };
		data = await new Response(counted(raw.body, report)).blob();
		if (!await valid(data)) throw new Error('Invalid boot file: ' + request.url);
	}
	// Independent Blob readers for preload, engine and cache, without teeing a
	// large unread Response. Only decoded sizes belong in the loader's progress.
	const headers = { 'Content-Type': wasm ? 'application/wasm' : 'application/octet-stream', 'Content-Length': String(data.size) };
	return { respond: () => new Response(data, { headers }), parts };
}

async function cacheFirst(event) {
	const url = event.request.url;
	const cache = await caches.open(CACHE);
	const hit = await cache.match(url, { ignoreVary: true });
	if (hit) return hit;
	if (BOOT.test(new URL(url).pathname)) {
		// A preload and the Emscripten request can race the same cache miss.
		if (!loading.has(url)) {
			const page = event.clientId && self.clients ? self.clients.get(event.clientId).catch(() => null) : null;
			const report = page && ((got) => { page.then((client) => client && client.postMessage({ type: 'boot-progress', url, got })); });
			const download = bootFile(cache, event.request, report);
			loading.set(url, download);
			event.waitUntil(download.then(async ({ respond, parts }) => {
				const response = respond();
				const kept = response.status === 200 && await keep(cache, url, response);
				loading.delete(url);
				if (kept && CORE.test(new URL(url).pathname)) await keepParts(cache, url, parts);
			}).catch(() => {}).finally(() => loading.delete(url)));
		}
		const { respond } = await loading.get(url);
		return respond();
	}
	const response = await fetch(event.request);
	if (response.status === 200) event.waitUntil(keep(cache, url, response.clone()));
	return response;
}

async function networkFirst(event) {
	const request = event.request;
	const cache = await caches.open(CACHE);
	// The page is kept under its address without the query (?pack=, ?touch=).
	const key = request.mode === 'navigate' ? request.url.split(/[?#]/)[0] : request.url;
	try {
		const response = await fetch(new Request(request, { cache: 'no-cache' }));
		if (response.status === 200) event.waitUntil(keep(cache, key, response.clone()));
		return response;
	} catch (e) {
		const hit = await cache.match(key, { ignoreVary: true, ignoreSearch: request.mode === 'navigate' });
		if (hit) return hit;
		throw e;
	}
}

self.addEventListener('fetch', (event) => {
	const request = event.request;
	if (request.method !== 'GET' || request.headers.has('range')) return;
	const url = new URL(request.url);
	if (url.origin !== self.location.origin || !url.pathname.startsWith(new URL(self.registration.scope).pathname)) return;
	if (url.pathname.endsWith('/sw.js')) return;
	event.respondWith(HASHED.test(url.pathname) && !url.search ? cacheFirst(event) : networkFirst(event));
});
