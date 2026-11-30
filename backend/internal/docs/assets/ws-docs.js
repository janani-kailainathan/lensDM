// Interactive playground for the lensDM chat WebSocket (/api/v1/chat/ws).
// Self-contained: no libraries, talks only to this server.
'use strict';

const WS_URL = `${location.protocol === 'https:' ? 'wss' : 'ws'}://${location.host}/api/v1/chat/ws`;
const STORAGE_KEY = 'lensdm.ws-docs.users';

document.getElementById('endpoint').textContent = `${WS_URL}?user_id=…`;

// ---------- small helpers ------------------------------------------------------

function el(tag, props = {}, ...children) {
  const node = document.createElement(tag);
  for (const [k, v] of Object.entries(props)) {
    if (k === 'class') node.className = v;
    else if (k === 'text') node.textContent = v;
    else if (k.startsWith('on')) node.addEventListener(k.slice(2), v);
    else node.setAttribute(k, v);
  }
  for (const c of children) if (c != null) node.append(c);
  return node;
}

// Render `code` spans from spec descriptions without ever using innerHTML.
function richText(text) {
  const frag = document.createDocumentFragment();
  String(text || '').split('`').forEach((part, i) => {
    frag.append(i % 2 ? el('code', { text: part }) : document.createTextNode(part));
  });
  return frag;
}

function clock() {
  const d = new Date();
  return d.toTimeString().slice(0, 8) + '.' + String(d.getMilliseconds()).padStart(3, '0');
}

function pretty(value) {
  return typeof value === 'string' ? value : JSON.stringify(value, null, 2);
}

function loadSaved() {
  try { return JSON.parse(localStorage.getItem(STORAGE_KEY)) || {}; } catch { return {}; }
}

function save(values) {
  try { localStorage.setItem(STORAGE_KEY, JSON.stringify(values)); } catch { /* storage unavailable */ }
}

// ---------- a chat client panel --------------------------------------------------

class ChatClient {
  constructor(label, mount) {
    this.label = label;
    this.ws = null;
    this.seq = 0;
    this.pending = new Map(); // client_id -> performance.now() at send
    this.roomId = null;
    this.nextCursor = null;
    this.peer = null;

    const node = document.getElementById('client-tpl').content.firstElementChild.cloneNode(true);
    mount.append(node);
    const q = (s) => node.querySelector(s);
    this.ui = {
      label: q('.label'), pill: q('.pill'), user: q('.user'), connect: q('.connect'),
      form: q('.composer'), type: q('.type'), to: q('.to'), body: q('.body'),
      mediaRow: q('.media-row'), media: q('.media'), send: q('.send'),
      rawToggle: q('.raw-toggle'), raw: q('.raw'), rawJson: q('.raw-json'), rawSend: q('.raw-send'),
      history: q('.history'), clear: q('.clear'), log: q('.log'),
    };
    this.ui.label.textContent = `Client ${label}`;

    this.ui.connect.addEventListener('click', () => (this.isOpen() || this.isConnecting() ? this.disconnect() : this.connect()));
    this.ui.user.addEventListener('keydown', (e) => { if (e.key === 'Enter') this.connect(); });
    this.ui.user.addEventListener('change', () => persistUsers());
    this.ui.type.addEventListener('change', () => this.syncType());
    this.ui.form.addEventListener('submit', (e) => { e.preventDefault(); this.sendComposed(); });
    this.ui.body.addEventListener('keydown', (e) => {
      if (e.key === 'Enter' && (e.metaKey || e.ctrlKey)) { e.preventDefault(); this.sendComposed(); }
    });
    this.ui.rawToggle.addEventListener('click', () => this.toggleRaw());
    this.ui.rawSend.addEventListener('click', () => this.sendRaw());
    this.ui.history.addEventListener('click', () => this.loadHistory());
    this.ui.clear.addEventListener('click', () => { this.ui.log.replaceChildren(); this.emptyHint(); });
    this.emptyHint();
  }

  isOpen() { return this.ws && this.ws.readyState === WebSocket.OPEN; }
  isConnecting() { return this.ws && this.ws.readyState === WebSocket.CONNECTING; }

  setState(state, text) {
    this.ui.pill.dataset.state = state;
    this.ui.pill.textContent = text;
    const open = state === 'open';
    this.ui.send.disabled = !open;
    this.ui.rawSend.disabled = !open;
    this.ui.connect.textContent = state === 'closed' ? 'Connect' : 'Disconnect';
    this.ui.user.disabled = state !== 'closed';
  }

  syncType() {
    this.ui.mediaRow.hidden = this.ui.type.value !== 'image';
  }

  toggleRaw(show) {
    this.ui.raw.hidden = show === undefined ? !this.ui.raw.hidden : !show;
    if (!this.ui.raw.hidden && !this.ui.rawJson.value.trim()) {
      this.ui.rawJson.value = pretty(this.composeFrame());
    }
  }

  emptyHint() {
    this.ui.log.append(el('li', { class: 'empty', text: 'Frames sent and received on this socket appear here.' }));
  }

  log(kind, dir, tag, extra, body) {
    this.ui.log.querySelector('.empty')?.remove();
    const meta = el('div', { class: 'meta' },
      el('span', { class: 'dir', text: dir }),
      el('span', { text: clock() }),
      tag ? el('span', { class: 'tag', text: tag }) : null,
      extra ? el('span', { text: extra }) : null);
    const item = el('li', { class: kind }, meta, body !== undefined ? el('pre', { text: pretty(body) }) : null);
    const log = this.ui.log;
    const atBottom = log.scrollHeight - log.scrollTop - log.clientHeight < 40;
    log.append(item);
    if (atBottom) log.scrollTop = log.scrollHeight;
  }

  connect() {
    const user = this.ui.user.value.trim();
    if (!user) { this.ui.user.focus(); return; }
    if (this.ws) this.ws.close();
    persistUsers();
    this.setState('connecting', 'connecting…');
    const url = `${WS_URL}?user_id=${encodeURIComponent(user)}`;
    this.log('sys', '•', 'connect', url);
    const ws = new WebSocket(url);
    this.ws = ws;
    let opened = false;

    ws.addEventListener('open', () => {
      opened = true;
      this.setState('open', 'connected');
      this.log('sys', '•', 'open', `connected as ${user}`);
      if (!this.ui.to.value && this.peer?.userId()) this.ui.to.value = this.peer.userId();
    });
    ws.addEventListener('message', (e) => this.receive(e.data));
    ws.addEventListener('close', (e) => {
      if (this.ws !== ws) return;
      this.setState('closed', 'disconnected');
      const why = e.reason ? ` "${e.reason}"` : '';
      const hint = !opened
        ? ' — handshake refused. Is the user_id a valid UUID of an existing user? (404 for unknown users)'
        : e.code === 1001 ? ' — going away (server shutdown, or this user connected elsewhere)' : '';
      this.log(opened && e.code === 1000 ? 'sys' : 'bad', '•', `close ${e.code}`, `${why}${hint}`);
      this.ws = null;
    });
  }

  disconnect() {
    if (this.ws) this.ws.close(1000, 'closed from playground');
  }

  userId() { return this.ui.user.value.trim(); }

  composeFrame() {
    const frame = { type: this.ui.type.value, to: this.ui.to.value.trim() };
    if (this.ui.body.value) frame.body = this.ui.body.value;
    if (frame.type === 'image') frame.media_key = this.ui.media.value.trim();
    frame.client_id = `${this.label.toLowerCase()}-${this.seq + 1}`;
    return frame;
  }

  sendComposed() {
    if (!this.isOpen()) return;
    this.seq += 1;
    const frame = this.composeFrame();
    frame.client_id = `${this.label.toLowerCase()}-${this.seq}`;
    this.transmit(JSON.stringify(frame), frame);
    this.ui.body.value = '';
    this.ui.body.focus();
  }

  sendRaw() {
    if (!this.isOpen()) return;
    const text = this.ui.rawJson.value;
    let parsed;
    try { parsed = JSON.parse(text); } catch { parsed = undefined; }
    this.transmit(text, parsed ?? text);
  }

  transmit(text, shown) {
    this.ws.send(text);
    if (shown && typeof shown === 'object' && shown.client_id) this.pending.set(String(shown.client_id), performance.now());
    this.log('out', '→', shown && shown.type ? `send ${shown.type}` : 'send', `${text.length} bytes`, shown);
  }

  receive(data) {
    let frame;
    try { frame = JSON.parse(data); } catch {
      this.log('bad', '←', 'unparseable', '', data);
      return;
    }
    let extra = '';
    if (frame.client_id && this.pending.has(frame.client_id)) {
      extra = `${(performance.now() - this.pending.get(frame.client_id)).toFixed(1)} ms after send`;
      this.pending.delete(frame.client_id);
    }
    if (frame.event === 'ack') extra = `delivered=${frame.delivered}${extra ? ' · ' + extra : ''}`;
    if (frame.message?.room_id && frame.message.room_id !== this.roomId) {
      this.roomId = frame.message.room_id;
      this.nextCursor = null;
      this.ui.history.textContent = 'Load history';
    }
    this.ui.history.disabled = !this.roomId;
    this.log(frame.event === 'error' ? 'bad' : 'in', '←', frame.event || 'frame', extra, frame);
  }

  async loadHistory() {
    if (!this.roomId) return;
    const params = new URLSearchParams({ room_id: this.roomId });
    if (this.nextCursor) params.set('cursor', this.nextCursor);
    const url = `/api/v1/chat/history?${params}`;
    try {
      const res = await fetch(url);
      const body = await res.json();
      const count = Array.isArray(body.messages) ? body.messages.length : 0;
      this.log(res.ok ? 'sys' : 'bad', '⇣', `GET history ${res.status}`, `${count} messages${body.next_cursor ? ' · more available' : ' · start of conversation'}`, body);
      this.nextCursor = res.ok ? body.next_cursor : this.nextCursor;
      this.ui.history.textContent = this.nextCursor ? 'Load older' : 'Load history';
    } catch (err) {
      this.log('bad', '⇣', 'history failed', String(err));
    }
  }

  loadExample(payload) {
    const frame = structuredClone(payload);
    if ('to' in frame && this.peer?.userId()) frame.to = this.peer.userId();
    this.ui.rawJson.value = pretty(frame);
    this.toggleRaw(true);
    this.ui.rawJson.scrollIntoView({ behavior: 'smooth', block: 'center' });
  }
}

// ---------- wiring ----------------------------------------------------------------

const mount = document.getElementById('clients');
const clientA = new ChatClient('A', mount);
const clientB = new ChatClient('B', mount);
clientA.peer = clientB;
clientB.peer = clientA;

function persistUsers() {
  save({ a: clientA.userId(), b: clientB.userId() });
}

const saved = loadSaved();
if (saved.a) clientA.ui.user.value = saved.a;
if (saved.b) clientB.ui.user.value = saved.b;
if (saved.a && saved.b) { clientA.ui.to.value = saved.b; clientB.ui.to.value = saved.a; }

window.addEventListener('beforeunload', () => { clientA.disconnect(); clientB.disconnect(); });

// "Create two test users" → POST /api/v1/users twice.
const seedBtn = document.getElementById('seed');
const seedStatus = document.getElementById('seed-status');
seedBtn.addEventListener('click', async () => {
  seedBtn.disabled = true;
  seedStatus.textContent = 'creating…';
  try {
    const suffix = Math.random().toString(36).slice(2, 8);
    const make = async (tag) => {
      const res = await fetch('/api/v1/users', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ username: `dev_${tag}_${suffix}`, display_name: `Dev ${tag.toUpperCase()}` }),
      });
      const body = await res.json();
      if (!res.ok) throw new Error(body.error || `HTTP ${res.status}`);
      return body;
    };
    const [a, b] = [await make('a'), await make('b')];
    for (const [client, user, peer] of [[clientA, a, b], [clientB, b, a]]) {
      client.disconnect();
      client.ui.user.value = user.id;
      client.ui.to.value = peer.id;
    }
    persistUsers();
    seedStatus.textContent = `created ${a.username} and ${b.username}`;
  } catch (err) {
    seedStatus.textContent = `failed: ${err.message}`;
  } finally {
    seedBtn.disabled = false;
  }
});

// ---------- packet reference from /asyncapi.json ----------------------------------

function resolve(spec, node, seen = new Set()) {
  if (!node || typeof node !== 'object') return node;
  if (node.$ref && typeof node.$ref === 'string' && node.$ref.startsWith('#/')) {
    if (seen.has(node.$ref)) return {};
    const target = node.$ref.slice(2).split('/').reduce((o, k) => (o ? o[k] : undefined), spec);
    return { ...resolve(spec, target, new Set(seen).add(node.$ref)), ...withoutRef(node) };
  }
  return node;
}

function withoutRef(node) {
  const { $ref, ...rest } = node;
  return rest;
}

function typeLabel(schema) {
  if (!schema) return '';
  const parts = [schema.type || (schema.properties ? 'object' : '')];
  if (schema.format) parts.push(schema.format);
  if (schema.enum) parts.push(schema.enum.map((v) => JSON.stringify(v)).join(' | '));
  if (schema.maxLength) parts.push(`≤ ${schema.maxLength} chars`);
  return parts.filter(Boolean).join(' · ');
}

function propertiesTable(spec, schema) {
  const props = Object.entries(schema.properties || {});
  if (!props.length) return null;
  const required = new Set(schema.required || []);
  const rows = props.map(([name, raw]) => {
    const prop = resolve(spec, raw);
    return el('tr', {},
      el('td', { text: name }),
      el('td', { text: typeLabel(prop) }),
      el('td', { class: required.has(name) ? 'req' : '', text: required.has(name) ? 'required' : '' }),
      el('td', {}, richText(prop.description || '')));
  });
  return el('div', { class: 'table-scroll' },
    el('table', {}, el('thead', {}, el('tr', {},
      el('th', { text: 'field' }), el('th', { text: 'type' }), el('th', { text: '' }), el('th', { text: 'description' }))),
    el('tbody', {}, ...rows)));
}

async function renderPackets() {
  const host = document.getElementById('packets');
  try {
    const res = await fetch('/asyncapi.json');
    if (!res.ok) throw new Error(`HTTP ${res.status}: ${await res.text()}`);
    const spec = await res.json();

    const direction = new Map();
    for (const op of Object.values(spec.operations || {})) {
      for (const ref of op.messages || []) {
        const msg = resolve(spec, ref);
        direction.set(msg.name, op.action === 'receive' ? 'c2s' : 's2c');
      }
    }

    const cards = Object.values(spec.channels?.chat?.messages || {}).map((ref) => {
      const msg = resolve(spec, ref);
      const dir = direction.get(msg.name) || 's2c';
      const payload = resolve(spec, msg.payload) || {};
      const examples = (msg.examples || []).map((ex) => {
        const actions = dir === 'c2s'
          ? el('div', { class: 'actions' },
            el('span', { class: 'muted', text: ex.summary || ex.name || 'example' }),
            el('button', { type: 'button', text: 'Load into A', onclick: () => clientA.loadExample(ex.payload) }),
            el('button', { type: 'button', text: 'Load into B', onclick: () => clientB.loadExample(ex.payload) }))
          : el('div', { class: 'actions' }, el('span', { class: 'muted', text: ex.summary || ex.name || 'example' }));
        return el('div', { class: 'example' }, actions, el('pre', { text: pretty(ex.payload) }));
      });
      return el('article', { class: 'packet' },
        el('div', { class: 'head' },
          el('h3', { text: msg.title || msg.name }),
          el('span', { class: `badge ${dir}`, text: dir === 'c2s' ? 'client → server' : 'server → client' })),
        msg.summary ? el('p', {}, richText(msg.summary)) : null,
        propertiesTable(spec, payload),
        ...examples);
    });
    host.replaceChildren(...cards);
  } catch (err) {
    host.replaceChildren(el('p', { class: 'muted', text: `Could not load /asyncapi.json — ${err.message}` }));
  }
}

renderPackets();
