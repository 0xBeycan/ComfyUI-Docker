// UI image: a Terminal tab in the bottom panel, next to Logs, like VS Code's terminal panel: one tab per
// shell, "+" opens another, the x on a tab ends its shell. The shells are Jupyter's, the same ones port
// 8888 shows (/terminals/<name>): each opening of the panel lists every running one, and they outlive
// the panel and a page reload. Caddy routes comfyui-docker/jupyter/api/terminals and
// .../terminals/websocket/<name> on ComfyUI's own address to Jupyter, behind the same login. The API
// image has no Caddy: the first request fails there and no tab is added.
import { app } from "../../scripts/app.js";

const BASE = "comfyui-docker/jupyter/";
// On macOS copy, paste and the app's shortcuts are Cmd keys, so every Ctrl key can go to the shell, as in
// VS Code. The test is xterm's own (navigator.platform).
const MAC = /Mac|iPhone|iPad|iPod/.test(navigator.platform);

// Jupyter refuses a POST or DELETE unless its _xsrf cookie equals the X-XSRFToken header, and sets that
// cookie only when it renders a page, which this route never does: so the panel sets one if none exists.
// Path=/ as Jupyter's own, so there is only ever one (Tornado would read only one of two).
function xsrf() {
	let token = document.cookie.match(/(?:^|;\s*)_xsrf=([^;]*)/)?.[1];
	if (!token) {
		token = Array.from(crypto.getRandomValues(new Uint8Array(16)), (b) => b.toString(16).padStart(2, "0")).join("");
		document.cookie = `_xsrf=${token}; Path=/; SameSite=Strict`;
	}
	return token;
}

function request(method, name = "", signal = undefined) {
	return fetch(`${BASE}api/terminals${name && `/${name}`}`, {
		method,
		cache: "no-store",
		headers: method === "GET" ? {} : { "X-XSRFToken": xsrf() },
		signal,
	});
}

// The frontend awaits every extension's import before it starts: a probe that gets no answer in 5 s counts
// as no route.
const running = await request("GET", "", AbortSignal.timeout(5000))
	.then((response) => (response.ok ? response.json() : null))
	.catch(() => null); // no terminals route (API image), or no answer in time

const STYLE = `
.comfyui-docker-terminal { display: flex; flex-direction: column; height: 100%; }
.comfyui-docker-terminal-bar { display: flex; flex-shrink: 0; align-items: center; gap: 2px; padding: 2px 8px; overflow-x: auto; border-bottom: 1px solid var(--border); }
.comfyui-docker-terminal-bar button { display: flex; align-items: center; gap: 8px; padding: 2px 8px; border: 0; border-radius: 4px; background: none; color: var(--muted-foreground); font: inherit; font-size: 12px; white-space: nowrap; cursor: pointer; }
.comfyui-docker-terminal-bar button:hover { background: var(--accent); color: var(--foreground); }
.comfyui-docker-terminal-bar button.active { background: var(--muted); color: var(--foreground); }
.comfyui-docker-terminal-bar .pi { font-size: 10px; }
.comfyui-docker-terminal-area { position: relative; flex-grow: 1; }
.comfyui-docker-terminal-area > div { position: absolute; inset: 4px 0 0 8px; }
`;

let Terminal, FitAddon; // xterm.js, loaded on the first opening (the API image has no vendor/ directory)
let loading, opening, link;
const terminals = new Map(); // name -> { name, term, fitAddon, host, tab, socket, failures }
let active = null;
let fitTimer;

function element(tag, properties = {}) {
	return Object.assign(document.createElement(tag), properties);
}

const root = element("div", { className: "comfyui-docker-terminal" });
const bar = element("div", { className: "comfyui-docker-terminal-bar" });
const area = element("div", { className: "comfyui-docker-terminal-area" });
const add = element("button", { title: "New terminal", onclick: () => create().catch(report) });
add.append(element("i", { className: "pi pi-plus" }));
bar.append(add);
root.append(bar, area);
// ComfyUI's shortcuts listen on window. xterm stops the keys it sends to the shell; the others (Ctrl+,
// Ctrl+`, Ctrl+Shift+E, ...) would still act on the graph. keyup passes, so a Shift held while focus
// moves is not left pressed. On macOS the Cmd keys pass too: xterm stops the few it sends to the shell
// (Cmd+Enter, Cmd+Backspace, ...), and without ComfyUI's Cmd+S, Cmd+O or Cmd+, the browser would open its
// own dialogs.
for (const type of ["keydown", "keypress"]) {
	root.addEventListener(type, (event) => (MAC && event.metaKey) || event.stopPropagation());
}

const resizeObserver = new ResizeObserver(() => {
	clearTimeout(fitTimer);
	fitTimer = setTimeout(fit, 25);
});

function report(error) {
	app.extensionManager.toast.error("Terminal", { description: String(error?.message ?? error) });
}

// The panel's own colours, so the terminal follows the colour palette (xterm keeps its ANSI colours).
function theme() {
	const style = getComputedStyle(document.documentElement);
	const color = (name) => style.getPropertyValue(name).trim();
	return {
		background: color("--background"),
		foreground: color("--foreground"),
		cursor: color("--foreground"),
		cursorAccent: color("--background"),
		selectionBackground: color("--primary"), // xterm makes an opaque one translucent
	};
}

// After a failure the next opening calls it again (open()): the panel's <style> is added once, and the
// stylesheet's <link> replaced.
async function load() {
	const vendor = (path) => new URL(`./vendor/${path}`, import.meta.url).href;
	if (!link) document.head.append(element("style", { textContent: STYLE }));
	link?.remove();
	link = element("link", { rel: "stylesheet", href: vendor("xterm/css/xterm.css") });
	const css = new Promise((resolve, reject) =>
		Object.assign(link, { onload: resolve, onerror: () => reject(new Error(`could not load ${link.href}`)) }),
	);
	document.head.append(link);
	const [xtermModule, fitModule] = await Promise.all([
		import(vendor("xterm/lib/xterm.mjs")),
		import(vendor("xterm-addon-fit/lib/addon-fit.mjs")),
		css,
	]);
	({ Terminal } = xtermModule);
	({ FitAddon } = fitModule);
	new MutationObserver(() => {
		const colors = theme();
		for (const { term } of terminals.values()) term.options.theme = colors;
	}).observe(document.documentElement, { attributeFilter: ["style", "class"] });
}

function send(t, message) {
	if (t.socket?.readyState === WebSocket.OPEN) t.socket.send(JSON.stringify(message));
}

// Fits the visible terminal and gives the shell its size. A hidden panel measures 0: never fit then, or
// the shell would shrink to a sliver.
function fit() {
	const t = terminals.get(active);
	if (!t?.term.element || !t.host.offsetParent || !t.host.clientWidth) return;
	t.fitAddon.fit();
	send(t, ["set_size", t.term.rows, t.term.cols]); // rows first: terminado's order
}

// A terminal that leaves the screen drops its size: terminado sizes a shell to its smallest viewer and
// skips the unsized ones (resize_to_smallest), so port 8888 showing the same shell is not held small.
function hide(t) {
	if (t) send(t, ["set_size", null, null]);
}

// Copy and paste stay with the browser (over plain HTTP, as on vast.ai, the clipboard API is off), as in
// VS Code: on macOS Cmd+C and Cmd+V; elsewhere Ctrl+C copies a selection and otherwise interrupts.
function browserKeys(term, event) {
	if (event.type !== "keydown" || !(MAC ? event.metaKey : event.ctrlKey)) return true;
	const key = event.key.toLowerCase();
	if (key === "c" && term.hasSelection()) {
		if (!MAC) setTimeout(() => term.clearSelection()); // after the copy, so the next Ctrl+C interrupts
		return false;
	}
	return key !== "v";
}

function connect(t) {
	const url = new URL(`${BASE}terminals/websocket/${t.name}`, location.href);
	url.protocol = url.protocol === "https:" ? "wss:" : "ws:";
	const socket = new WebSocket(url);
	t.socket = socket;
	socket.onmessage = (event) => {
		const [type, data] = JSON.parse(event.data);
		if (type === "setup") {
			t.failures = 0;
			t.term.reset(); // Jupyter replays the shell's recent output next, on every connect
			if (t.name === active) fit();
		} else if (type === "stdout") {
			t.term.write(data);
		} else if (type === "disconnect") {
			remove(t.name); // the shell exited
		}
	};
	// Dropped (a proxy's timeout, a network change): reconnect while the shell runs, after 1 s, 2 s, 4 s, ...
	// up to 30 s. The fifth failure in a row says so in the terminal; the next connect's reset clears it.
	socket.onclose = async () => {
		if (t.socket !== socket) return; // closed by remove()
		const response = await request("GET", t.name).catch(() => null);
		if (t.socket !== socket) return;
		if (response?.status === 404) return remove(t.name);
		t.failures += 1;
		if (t.failures === 5) t.term.write("\r\n[terminal unreachable, still trying to reconnect]\r\n");
		setTimeout(() => t.socket === socket && connect(t), Math.min(1000 * 2 ** (t.failures - 1), 30000));
	};
}

function attach(name) {
	if (terminals.has(name)) return;
	const term = new Terminal({ theme: theme() });
	const fitAddon = new FitAddon();
	term.loadAddon(fitAddon);
	const close = element("i", { className: "pi pi-times", title: "Close terminal (ends its shell)" });
	const tab = element("button", {
		onclick: (event) => (event.target === close ? end(name).catch(report) : select(name, true)),
	});
	tab.append(`Terminal ${name}`, close);
	const t = { name, term, fitAddon, host: element("div"), tab, socket: null, failures: 0 };
	term.attachCustomKeyEventHandler((event) => browserKeys(term, event));
	term.onData((data) => send(t, ["stdin", data]));
	terminals.set(name, t);
	area.append(t.host);
	bar.insertBefore(tab, add);
	connect(t);
}

function select(name, focus = false) {
	if (name !== active) hide(terminals.get(active));
	active = name;
	for (const [n, t] of terminals) {
		t.host.hidden = n !== name;
		t.tab.classList.toggle("active", n === name);
	}
	const t = terminals.get(name);
	if (!t || !root.isConnected) {
		if (focus && root.isConnected) add.focus(); // none left: keys still stay out of ComfyUI's shortcuts
		return;
	}
	if (!t.term.element) t.term.open(t.host); // xterm measures its font on open: only once visible
	requestAnimationFrame(() => {
		fit();
		if (focus) t.term.focus();
	});
}

function remove(name) {
	const t = terminals.get(name);
	if (!t) return;
	// Removing the focused terminal or tab drops the focus to <body>, where the next keys would run
	// ComfyUI's shortcuts: if the panel had it, it goes to the terminal shown next.
	const focused = root.contains(document.activeElement);
	const names = [...terminals.keys()];
	const index = names.indexOf(name);
	terminals.delete(name);
	const socket = t.socket;
	t.socket = null;
	socket?.close();
	t.term.dispose();
	t.host.remove();
	t.tab.remove();
	select(active === name ? (names[index + 1] ?? names[index - 1] ?? null) : active, focused);
}

async function create() {
	const response = await request("POST");
	if (!response.ok) throw new Error(`could not start a shell (${response.status})`);
	const { name } = await response.json();
	attach(name);
	select(name, true);
}

// Ends the shell for every viewer, port 8888's included.
async function end(name) {
	const response = await request("DELETE", name);
	if (!response.ok && response.status !== 404) throw new Error(`could not end terminal ${name} (${response.status})`);
	remove(name);
}

// On each opening of the tab: a tab per running shell (port 8888 may have started or ended some since), or
// a new shell when none runs.
async function open() {
	await (loading ??= load().catch((error) => {
		loading = null; // the next opening tries again
		throw error;
	}));
	// Only tabs that existed before the request are checked against the list: one "+" opened meanwhile stays.
	// A failed list keeps the tabs as they are.
	const before = [...terminals.keys()];
	const response = await request("GET").catch(() => null);
	if (response?.ok) {
		const names = (await response.json()).map(({ name }) => name);
		for (const name of before) if (!names.includes(name)) remove(name);
		for (const name of names) attach(name);
	} else if (!terminals.size) {
		throw new Error(`could not list the terminals (${response?.status ?? "network error"})`);
	}
	if (terminals.size) select(terminals.has(active) ? active : terminals.keys().next().value, true);
	else await create();
}

if (Array.isArray(running)) {
	app.registerExtension({
		name: "ComfyUIDocker.Terminal",
		bottomPanelTabs: [
			{
				id: "comfyui-docker-terminal",
				title: "Terminal",
				type: "custom",
				// Called on every opening of the tab with a new container (the panel unmounts a hidden tab),
				// and again by Vue with the same one: the root, and with it the live terminals, moves over.
				render(container) {
					container.style.height = "100%";
					if (root.parentElement === container) return;
					container.append(root);
					resizeObserver.observe(root);
					opening ??= open()
						.catch(report)
						.finally(() => (opening = null));
				},
				// The shells and their connections stay, so switching to Logs or closing the panel loses nothing;
				// the one on screen drops its size (hide()).
				destroy() {
					resizeObserver.disconnect();
					hide(terminals.get(active));
				},
			},
		],
	});
}
