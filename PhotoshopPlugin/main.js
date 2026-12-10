// Pro Tablet Center ↔ Photoshop köprüsü (UXP).
// Pro Center, 127.0.0.1:47913 üzerinde WebSocket sunucusu açar. Bu eklenti:
//  - etkin aracın opaklık / akış değerini ve etkin katman adını Pro Center'a bildirir (kadran adımları gerçek değerden başlar),
//  - Pro Center'ın "set" isteğiyle opaklık / akışı doğrudan ayarlamayı dener; başaramazsa ok:false döner ve
//    Pro Center rakam tuşlarına (opaklık) / ⇧+rakama (akış) geri düşer.
const { app, action, core } = require("photoshop");

const PORT = 47913;
let ws = null;
let lastSent = "";

function setStatus(on, text) {
  const dot = document.getElementById("dot");
  const st = document.getElementById("status");
  if (dot) dot.className = on ? "dot on" : "dot";
  if (st) st.textContent = text;
}

function send(obj) {
  if (ws && ws.readyState === 1) ws.send(JSON.stringify(obj));
}

async function readState() {
  let opacity = null, flow = null, tool = null, layer = null;
  try {
    const r = await action.batchPlay([{
      _obj: "get",
      _target: [{ _property: "tool" }, { _ref: "application", _enum: "ordinal", _value: "targetEnum" }]
    }], {});
    const d = r && r[0] ? r[0] : {};
    const o = d.currentToolOptions || {};
    if (typeof o.opacity === "number") opacity = Math.round(o.opacity);
    if (typeof o.flow === "number") flow = Math.round(o.flow);
    tool = d.tool && d.tool._enum ? d.tool._enum : (app.currentTool ? app.currentTool.id : null);
  } catch (e) { /* belge yokken ya da araç seçeneği okunamazken sessiz geç */ }
  try {
    const doc = app.activeDocument;
    if (doc && doc.activeLayers && doc.activeLayers.length) layer = doc.activeLayers[0].name;
  } catch (e) {}
  return { type: "state", tool, opacity, flow, layer };
}

async function push(force) {
  const s = await readState();
  const key = JSON.stringify(s);
  if (force || key !== lastSent) {
    lastSent = key;
    send(s);
    const v = document.getElementById("vals");
    if (v) v.textContent = [s.opacity != null ? "Opaklık %" + s.opacity : null, s.flow != null ? "Akış %" + s.flow : null, s.layer]
      .filter(Boolean).join(" · ");
  }
}

async function setValue(id, key, value) {
  let ok = false;
  try {
    const toolID = app.currentTool ? app.currentTool.id : null;
    if (toolID && (key === "opacity" || key === "flow")) {
      await core.executeAsModal(async () => {
        const to = { _obj: "currentToolOptions" };
        to[key] = value;
        await action.batchPlay([{ _obj: "set", _target: [{ _ref: toolID }], to }], {});
      }, { commandName: "Pro Tablet Center" });
      const s = await readState();
      ok = s[key] === value;
    }
  } catch (e) { ok = false; }
  send({ type: "ack", id, ok });
  push(true);
}

function connect() {
  try {
    ws = new WebSocket("ws://127.0.0.1:" + PORT);
  } catch (e) {
    ws = null; setTimeout(connect, 3000); return;
  }
  ws.onopen = () => {
    setStatus(true, "Pro Tablet Center: bağlı");
    send({ type: "hello", app: "photoshop", version: String(app.version || "") });
    push(true);
  };
  ws.onclose = () => {
    setStatus(false, "Pro Tablet Center: bağlı değil (açık mı?)");
    ws = null; setTimeout(connect, 3000);
  };
  ws.onerror = () => {};
  ws.onmessage = (e) => {
    let m; try { m = JSON.parse(e.data); } catch (x) { return; }
    if (m.type === "set") setValue(m.id, m.key, m.value);
    else if (m.type === "ping") push(true);
  };
}

// Araç / katman değişince ve düzenli aralıkla durum bildir
try { action.addNotificationListener(["select", "set", "make", "delete"], () => push(false)); } catch (e) {}
setInterval(() => push(false), 500);
connect();
