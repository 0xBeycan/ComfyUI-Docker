// UI image: File manager and Terminal buttons in the frontend's action bar, each opening a new tab.
// Caddy answers GET comfyui-docker/links with their public addresses (RunPod proxy, vast.ai mapped
// ports, or a bare ":port" for the host the page came from) and, on RunPod and vast.ai, the link token,
// which lets the new tab in without a second login. The API image has no Caddy, the request fails
// there, and no button is added.
import { app } from "../../scripts/app.js";

async function links() {
	try {
		const response = await fetch("comfyui-docker/links", { cache: "no-store" });
		return response.ok ? await response.json() : null;
	} catch {
		return null; // no links route: API image
	}
}

// The tab opens at once (a popup blocker allows that only during the click); the address is read
// at click time, so a container restart's new token is used without reloading ComfyUI.
async function open(service) {
	const tab = window.open("", "_blank");
	if (!tab) return;
	tab.opener = null;
	const current = await links();
	const url = current?.[service];
	if (!url) {
		tab.close();
		return;
	}
	const base = url.startsWith(":") ? `${location.protocol}//${location.hostname}${url}` : url;
	tab.location.href = current.token ? `${base}/?token=${encodeURIComponent(current.token)}` : `${base}/`;
}

const available = await links();
if (available?.files && available?.terminal) {
	app.registerExtension({
		name: "ComfyUIDocker.Links",
		actionBarButtons: [
			{ icon: "icon-[lucide--folder-open] size-4", tooltip: "File manager", onClick: () => open("files") },
			{ icon: "icon-[lucide--terminal] size-4", tooltip: "Terminal", onClick: () => open("terminal") },
		],
	});
}
