import { c as t } from "./tsAi.worker-B2gB6i9d.js";
const r = {
	async vibrate(r) {
		try {
			return {
				status: "ok",
				data: await t("plugin:haptics|vibrate", { duration: r })
			};
		} catch (a) {
			if (a instanceof Error) throw a;
			return {
				status: "error",
				error: a
			};
		}
	},
	async impactFeedback(r) {
		try {
			return {
				status: "ok",
				data: await t("plugin:haptics|impact_feedback", { style: r })
			};
		} catch (a) {
			if (a instanceof Error) throw a;
			return {
				status: "error",
				error: a
			};
		}
	},
	async notificationFeedback(r) {
		try {
			return {
				status: "ok",
				data: await t("plugin:haptics|notification_feedback", { type: r })
			};
		} catch (a) {
			if (a instanceof Error) throw a;
			return {
				status: "error",
				error: a
			};
		}
	},
	async selectionFeedback() {
		try {
			return {
				status: "ok",
				data: await t("plugin:haptics|selection_feedback")
			};
		} catch (r) {
			if (r instanceof Error) throw r;
			return {
				status: "error",
				error: r
			};
		}
	}
};
async function a(t) {
	return r.vibrate(t);
}
async function e(t) {
	return r.impactFeedback(t);
}
async function n(t) {
	return r.notificationFeedback(t);
}
async function c() {
	return r.selectionFeedback();
}
export { e as impactFeedback, n as notificationFeedback, c as selectionFeedback, a as vibrate };
