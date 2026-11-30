"undefined" != typeof globalThis && void 0 === globalThis.__IS_GRID_DEV__ && (globalThis.__IS_GRID_DEV__ = !1);
const e = "W";
var t = "" + new URL("ai_engine-C4dB-a7U.wasm", import.meta.url).href;
let a = null;
async function o() {
	if (a) return a;
	if ("undefined" != typeof process && process.versions && process.versions.node) {
		const { initWasmNode: e } = await import("./nodeLoader");
		a = await e();
	} else {
		const e = (await import("./ai_engine-BHaLOPu9.js")).default;
		a = await e({ locateFile: (e) => e.endsWith(".wasm") ? t : e });
	}
	return a;
}
self.onmessage = async (t) => {
	const { type: a, params: i, flatBoard: r, flatReserves: s, color: n, difficulty: l, reserves: c } = t.data;
	try {
		const t = await o();
		if ("UPDATE_PARAMS" === a) return void (t.update_evaluation_params && t.update_evaluation_params(i));
		if ("CLEAR_TT" === a) return void (t.clear_tt && t.clear_tt());
		t._tables_initialized || (t.init_tables(), t._tables_initialized = !0);
		const p = (e, t) => {
			const a = ("hard" === e ? 12e3 : "normal" === e ? 6e3 : 2e3) + 200 * t;
			return Math.min(a, 15e3);
		}, _ = p(l, c?.level || 1), f = n === e ? 0 : 1, d = t.computeAIMove(r, s, f, _);
		if (!d) return void self.postMessage({
			type: "SUCCESS",
			action: null
		});
		if ("string" == typeof d) throw new Error(`C++ Engine Fatal Error: ${d}`);
		const u = {
			type: d.type,
			to: {
				r: d.to.r,
				c: d.to.c
			},
			from: d.from ? {
				r: d.from.r,
				c: d.from.c
			} : void 0,
			pieceType: d.pieceType
		};
		self.postMessage({
			type: "SUCCESS",
			action: u
		});
	} catch (p) {
		self.postMessage({
			type: "ERROR",
			error: p
		});
	}
};
